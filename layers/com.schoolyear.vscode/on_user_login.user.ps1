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

# Models offered by the AI endpoint. The id is sent to the endpoint as the model name.
# Keep this in sync with what the backend serves.
$models = @(
    @{
        id              = "accounts/fireworks/models/glm-5p3-flash"
        name            = "Schoolyear AI"
        toolCalling     = $true
        vision          = $false
        maxInputTokens  = 64000
        maxOutputTokens = 4000
    }
)

if ([string]::IsNullOrWhiteSpace($aiToken) -or [string]::IsNullOrWhiteSpace($aiBaseUrl)) {
    # Remove a config left over from an earlier session, so no stale token stays on disk.
    if (Test-Path -LiteralPath $chatLanguageModelsPath) {
        Remove-Item -LiteralPath $chatLanguageModelsPath -Force
        Write-Host "${scriptLogPrefix}: Removed existing chat model config at $chatLanguageModelsPath"
    }
    Write-Host "${scriptLogPrefix}: SY_AI_TOKEN or SY_AI_BASE_URL not set, skipping AI chat setup"
    return
}

if (!(Test-Path -LiteralPath $vsCodeUserSettingsPath)) {
    throw "VS Code user settings folder was not found at $vsCodeUserSettingsPath"
}

# The backend sends a base URL like https://api.schoolyear.app/v2/ai and serves <base>/chat/completions.
# Give VS Code the full endpoint URL. Otherwise VS Code inserts /v1 and the request hits <base>/v1/chat/completions.
$chatCompletionsUrl = $aiBaseUrl.TrimEnd('/')
if (-not $chatCompletionsUrl.EndsWith("/chat/completions")) {
    $chatCompletionsUrl = "$chatCompletionsUrl/chat/completions"
}

$modelEntries = @(
    foreach ($model in $models) {
        [ordered]@{
            id              = $model.id
            name            = $model.name
            url             = $chatCompletionsUrl
            toolCalling     = $model.toolCalling
            vision          = $model.vision
            maxInputTokens  = $model.maxInputTokens
            maxOutputTokens = $model.maxOutputTokens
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

Write-Host "${scriptLogPrefix}: Wrote chat model config with $($models.Count) model(s) for $chatCompletionsUrl to $chatLanguageModelsPath"
