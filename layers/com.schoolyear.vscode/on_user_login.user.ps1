# This script is executed every time a user logs into the VM which may be more than once
# Keep in mind that the student is waiting in the exam session for this script to finish
# You should not do any long running actions
#
# This script is executed as the user logging in, typically without admin rights.
# It runs before the student opens VS Code, so the chat models are ready on first launch.
#
# It configures VS Code chat to use the Schoolyear AI endpoint through a custom endpoint
# (BYOK) model, written to chatLanguageModels.json in the portable user data folder.
# The token goes into an explicit Authorization header. This avoids VS Code's encrypted
# secret storage, which a script cannot write to.
#
# The VDI browser passes the AI values as environment variables, not as parameters:
#   SY_AI_BASE_URL  Base URL of the OpenAI compatible AI endpoint
#   SY_AI_TOKEN     Bearer token for that endpoint
# Both are unset when AI is not enabled for the exam.

Param (
    [Parameter(Mandatory = $true)]
    [string]$uid,          # SID of the Windows user logging in

    [Parameter(Mandatory = $true)]
    [string]$gid,          # SID of the Windows user logging in

    [Parameter(Mandatory = $true)]
    [string]$username,     # Username of the Windows user logging in

    [Parameter(Mandatory = $true)]
    [string]$homedir,      # Absolute path to the user's home directory

    # To make sure this script doesn't break when new parameters are added
    [Parameter(ValueFromRemainingArguments)]
    [string[]]$RemainingArgs
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$scriptLogPrefix = "VSCode AI"
$vsCodeUserSettingsPath = "C:\VSCode\data\user-data\User"
$chatLanguageModelsPath = Join-Path $vsCodeUserSettingsPath "chatLanguageModels.json"

$aiBaseUrl = [Environment]::GetEnvironmentVariable("SY_AI_BASE_URL")
$aiToken = [Environment]::GetEnvironmentVariable("SY_AI_TOKEN")

# The /models endpoint only returns model ids, so these capabilities apply to every model.
$modelDefaults = @{
    toolCalling     = $true
    vision          = $false
    maxInputTokens  = 64000
    maxOutputTokens = 4000
}
# The student waits for this script, so keep the worst case short:
# 4 attempts of at most 5 seconds, with 1, 2 and 4 seconds back-off in between, is about 27 seconds.
$modelsRequestTimeoutSeconds = 5
$modelsRequestMaxAttempts = 4
$modelsRequestInitialBackoffSeconds = 1

function Remove-ChatModelConfig {
    # Remove a config left over from an earlier session, so no stale token stays on disk.
    if (Test-Path -LiteralPath $chatLanguageModelsPath) {
        Remove-Item -LiteralPath $chatLanguageModelsPath -Force
        Write-Host "${scriptLogPrefix}: Removed existing chat model config at $chatLanguageModelsPath"
    }
}

if ([string]::IsNullOrWhiteSpace($aiToken) -or [string]::IsNullOrWhiteSpace($aiBaseUrl)) {
    Remove-ChatModelConfig
    Write-Host "${scriptLogPrefix}: SY_AI_TOKEN or SY_AI_BASE_URL not set, skipping AI chat setup"
    return
}

if (!(Test-Path -LiteralPath $vsCodeUserSettingsPath)) {
    throw "VS Code user settings folder was not found at $vsCodeUserSettingsPath"
}

# The backend sends a base URL like https://api.schoolyear.app/v2/ai and serves <base>/chat/completions
# and <base>/models. Give VS Code the full endpoint URL. Otherwise VS Code inserts /v1 and the request
# hits <base>/v1/chat/completions.
$aiBaseUrl = $aiBaseUrl.TrimEnd('/')
if ($aiBaseUrl.EndsWith("/chat/completions")) {
    $aiBaseUrl = $aiBaseUrl.Substring(0, $aiBaseUrl.Length - "/chat/completions".Length)
}
$chatCompletionsUrl = "$aiBaseUrl/chat/completions"
$modelsUrl = "$aiBaseUrl/models"

function Get-HttpStatusCode {
    param ($ErrorRecord)
    # Windows PowerShell 5.1 throws a WebException, PowerShell 7 an HttpResponseException.
    # Both carry the response, if there was one, with a StatusCode.
    $response = $ErrorRecord.Exception.PSObject.Properties['Response']
    if ($null -ne $response -and $null -ne $response.Value) {
        return [int]$response.Value.StatusCode
    }
    return $null
}

# Invoke-RestMethod has no exponential back-off (PowerShell 7 retries at a fixed interval, 5.1 not at all).
function Invoke-RestMethodWithRetry {
    param (
        [Parameter(Mandatory = $true)] [string]$Uri,
        [Parameter(Mandatory = $true)] [hashtable]$Headers
    )

    $backoffSeconds = $modelsRequestInitialBackoffSeconds
    for ($attempt = 1; ; $attempt++) {
        try {
            return Invoke-RestMethod -Uri $Uri -Method Get -Headers $Headers -TimeoutSec $modelsRequestTimeoutSeconds -UseBasicParsing
        } catch {
            $statusCode = Get-HttpStatusCode $_
            # A 4xx other than 429 (e.g. an invalid token, or AI not enabled for the exam) won't change by retrying.
            $retryable = $null -eq $statusCode -or $statusCode -ge 500 -or $statusCode -eq 429
            if (-not $retryable -or $attempt -ge $modelsRequestMaxAttempts) {
                throw "Request to $Uri failed after $attempt attempt(s): $($_.Exception.Message)"
            }
            Write-Warning "${scriptLogPrefix}: Request to $Uri failed (attempt $attempt/$modelsRequestMaxAttempts): $($_.Exception.Message) Retrying in $backoffSeconds second(s)"
            Start-Sleep -Seconds $backoffSeconds
            $backoffSeconds *= 2
        }
    }
}

# Ask the backend which models this exam allows. The list is configured per exam, so it can't be hardcoded.
# AI is enabled for this exam (the VDI browser passed a token), so a failure here is an error.
try {
    $modelsResponse = Invoke-RestMethodWithRetry -Uri $modelsUrl -Headers @{ Authorization = "Bearer $aiToken" }
} catch {
    Remove-ChatModelConfig
    throw
}

# An empty list is valid: the backend sends it when the exam allows no models.
# The provider is still configured then, just without models.
$modelIds = @($modelsResponse.data | ForEach-Object { $_.id } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
if ($modelIds.Count -eq 0) {
    Write-Warning "${scriptLogPrefix}: $modelsUrl returned no models, configuring the provider without models"
}

$modelEntries = @(
    foreach ($modelId in $modelIds) {
        [ordered]@{
            # The id is sent to the endpoint as the model name.
            id              = $modelId
            # Show the last path segment, e.g. "glm-5p3-flash" for "accounts/fireworks/models/glm-5p3-flash".
            name            = ($modelId -split '/')[-1]
            url             = $chatCompletionsUrl
            toolCalling     = $modelDefaults.toolCalling
            vision          = $modelDefaults.vision
            maxInputTokens  = $modelDefaults.maxInputTokens
            maxOutputTokens = $modelDefaults.maxOutputTokens
            requestHeaders  = [ordered]@{
                Authorization = "Bearer $aiToken"
            }
        }
    }
)

$provider = [ordered]@{
    name    = "Schoolyear AI"
    vendor  = "customendpoint"
    # VS Code requires an apiKey value. The real token is sent through requestHeaders above.
    apiKey  = "unused"
    apiType = "chat-completions"
    models  = $modelEntries
}

# -InputObject with an array keeps the top level a JSON array, also when there is one provider.
$json = ConvertTo-Json -InputObject @($provider) -Depth 10

# Write UTF-8 without BOM, VS Code's JSON reader does not expect a BOM.
[System.IO.File]::WriteAllText($chatLanguageModelsPath, $json, (New-Object System.Text.UTF8Encoding $false))

Write-Host "${scriptLogPrefix}: Wrote chat model config with $($modelIds.Count) model(s) ($($modelIds -join ', ')) for $chatCompletionsUrl to $chatLanguageModelsPath"
