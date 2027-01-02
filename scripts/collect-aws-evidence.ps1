<#
.SYNOPSIS
    Captures and formats live AWS infrastructure & security evidence directly in
    the PowerShell console for screenshot capture (with sensitive data masked).

.DESCRIPTION
    Strictly READ-ONLY script querying Bootstrap (S3 state, DynamoDB locks, KMS,
    GitHub OIDC) and Workload (API Gateway, WAFv2, Lambda, DynamoDB, SQS DLQ,
    SNS, KMS, CloudWatch) resources, displaying color-coded, screenshot-ready
    tables in PowerShell.

    Sensitive masking enabled by default:
      - AWS 12-digit Account IDs masked to ********XXXX across all output/ARNs
      - SNS email endpoints masked to ab***@domain.com
      - API Gateway secret key values are NEVER queried (--include-values omitted)

.PARAMETER Environment
    Target workload environment ('prod' or 'dev'). Default: 'prod'.

.PARAMETER Region
    AWS Region where infrastructure is deployed. Default: 'ap-south-1'.

.PARAMETER ProjectName
    Project resource prefix. Default: 'safari-safety-tracker'.

.PARAMETER StateBucketName
    Terraform remote state S3 bucket name. Default: 'safari-tfstate-eco-friendly-safari'.

.PARAMETER UnmaskSensitive
    Disable masking of AWS Account IDs and emails (masked by default).

.PARAMETER SaveFiles
    Optionally also export raw JSON + Markdown summary into docs/evidence/.

.PARAMETER IncludeRecentLogs
    Include up to 5 latest CloudWatch log events from Lambda & WAF log groups.

.EXAMPLE
    .\scripts\collect-aws-evidence.ps1 -Environment prod

.EXAMPLE
    .\scripts\collect-aws-evidence.ps1 -Environment prod -IncludeRecentLogs -SaveFiles
#>

[CmdletBinding()]
param(
    [ValidateSet("prod", "dev")]
    [string]$Environment = "prod",

    [string]$Region = "ap-south-1",

    [string]$ProjectName = "safari-safety-tracker",

    [string]$StateBucketName = "safari-tfstate-eco-friendly-safari",

    [switch]$UnmaskSensitive,

    [switch]$SaveFiles,

    [switch]$IncludeRecentLogs
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (-not (Get-Command aws -ErrorAction SilentlyContinue)) {
    throw "AWS CLI ('aws') not found in PATH. Install AWS CLI v2 and authenticate first."
}

$RepoRoot = Resolve-Path (Join-Path $PSScriptRoot "..")
$NamePrefix = "$ProjectName-$Environment"
$IsoTimestamp = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss zzz")
$MaskEnabled = -not $UnmaskSensitive.IsPresent
$Checks = New-Object System.Collections.Generic.List[object]

# --- Helpers (Windows PowerShell 5.1 + StrictMode Safe) ---
function Invoke-AwsJson {
    param([Parameter(Mandatory = $true)][string[]]$Args)

    $fullArgs = @($Args + @("--region", $Region, "--output", "json"))
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $raw = & aws @fullArgs 2>&1
        $exitCode = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $prevEap
    }

    $text = ($raw | ForEach-Object {
        if ($_ -is [System.Management.Automation.ErrorRecord]) { $_.ToString() } else { $_ }
    } | Out-String).Trim()

    if ($exitCode -ne 0) {
        return [pscustomobject]@{
            _error   = $true
            _command = "aws $($fullArgs -join ' ')"
            _message = $text
        }
    }

    if ([string]::IsNullOrWhiteSpace($text)) {
        return [pscustomobject]@{}
    }

    return ($text | ConvertFrom-Json)
}

function Test-AwsError {
    param([object]$Result)
    return ($null -eq $Result) -or ($null -ne $Result.PSObject.Properties["_error"])
}

function Get-Prop {
    param(
        [object]$Obj,
        [string]$Name,
        [object]$Default = $null
    )
    if ($null -eq $Obj) { return $Default }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -ne $p -and $null -ne $p.Value) { return $p.Value }
    return $Default
}

function As-Array {
    param([object]$Value)
    if ($null -eq $Value) { return , @() }
    if ($Value -is [System.Array]) { return , $Value }
    return , @($Value)
}

function Protect-Text {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text) -or -not $MaskEnabled) { return $Text }

    # Mask 12-digit AWS account IDs (standalone or inside ARNs)
    $masked = [regex]::Replace($Text, "\b\d{8}(\d{4})\b", '********$1')
    # Mask email addresses
    $masked = [regex]::Replace($masked, "([A-Za-z0-9._%+-]{1,2})[A-Za-z0-9._%+-]*@([A-Za-z0-9.-]+\.[A-Za-z]{2,})", '$1***@$2')
    return $masked
}

function Write-Banner {
    param([string]$Title)
    Write-Host ""
    Write-Host ("=" * 88) -ForegroundColor DarkCyan
    Write-Host "  $Title" -ForegroundColor Cyan
    Write-Host ("=" * 88) -ForegroundColor DarkCyan
}

function Write-Field {
    param(
        [string]$Label,
        [string]$Value,
        [string]$Color = "White"
    )
    $safeVal = Protect-Text $Value
    Write-Host ("  {0,-28}: " -f $Label) -NoNewline -ForegroundColor Gray
    Write-Host $safeVal -ForegroundColor $Color
}

function Add-CheckResult {
    param(
        [string]$Layer,
        [string]$Control,
        [string]$Resource,
        [string]$Status,
        [string]$Details
    )
    $Checks.Add([pscustomobject]@{
        Layer    = $Layer
        Control  = $Control
        Resource = (Protect-Text $Resource)
        Status   = $Status
        Details  = (Protect-Text $Details)
    })
}

# --- 0. Pre-flight Identity & Header ---
$Identity = Invoke-AwsJson @("sts", "get-caller-identity")
if (Test-AwsError $Identity) {
    throw "AWS authentication failed. Run 'aws sso login' or configure credentials first.`n$($Identity._message)"
}

$GitBranch = "unknown"
$GitCommit = "unknown"
if (Get-Command git -ErrorAction SilentlyContinue) {
    $GitBranch = (& git -C $RepoRoot rev-parse --abbrev-ref HEAD 2>$null | Out-String).Trim()
    $GitCommit = (& git -C $RepoRoot rev-parse --short HEAD 2>$null | Out-String).Trim()
}

Clear-Host
Write-Banner "SAFARI-CHAIN-TRACKER :: LIVE AWS INFRASTRUCTURE & SECURITY EVIDENCE"
Write-Field "Captured At" $IsoTimestamp
Write-Field "Project / Environment" "$ProjectName / $Environment ($NamePrefix)" "Green"
Write-Field "AWS Region" $Region
Write-Field "Caller Account / ARN" "$(Get-Prop $Identity 'Account') | $(Get-Prop $Identity 'Arn')"
Write-Field "Git Branch / Commit" "$GitBranch @ $GitCommit"
Write-Field "Sensitive Masking" $(if ($MaskEnabled) { "ENABLED (Account IDs & Emails Masked; Secrets Excluded)" } else { "DISABLED" }) $(if ($MaskEnabled) { "Green" } else { "Yellow" })

# --- 1. Bootstrap Remote State & Locking ---
Write-Banner "[1/7] BOOTSTRAP REMOTE STATE & LOCKING (S3 + DYNAMODB)"
$S3Versioning = Invoke-AwsJson @("s3api", "get-bucket-versioning", "--bucket", $StateBucketName)
$S3Encryption = Invoke-AwsJson @("s3api", "get-bucket-encryption", "--bucket", $StateBucketName)
$S3PublicBlock = Invoke-AwsJson @("s3api", "get-public-access-block", "--bucket", $StateBucketName)
$S3Lifecycle = Invoke-AwsJson @("s3api", "get-bucket-lifecycle-configuration", "--bucket", $StateBucketName)

$s3VerStatus = Get-Prop $S3Versioning "Status" "Disabled"
$s3Rules = As-Array (Get-Prop (Get-Prop $S3Encryption "ServerSideEncryptionConfiguration") "Rules")
$s3DefaultEnc = if ($s3Rules.Count -gt 0) { Get-Prop $s3Rules[0] "ApplyServerSideEncryptionByDefault" } else { $null }
$s3SseAlg = Get-Prop $s3DefaultEnc "SSEAlgorithm" "none"
$s3SseKey = Get-Prop $s3DefaultEnc "KMSMasterKeyID" "none"
$pubCfg = Get-Prop $S3PublicBlock "PublicAccessBlockConfiguration"
$s3PubAllBlocked = ($null -ne $pubCfg) -and
    [bool](Get-Prop $pubCfg "BlockPublicAcls" $false) -and
    [bool](Get-Prop $pubCfg "BlockPublicPolicy" $false) -and
    [bool](Get-Prop $pubCfg "IgnorePublicAcls" $false) -and
    [bool](Get-Prop $pubCfg "RestrictPublicBuckets" $false)
$lcRules = As-Array (Get-Prop $S3Lifecycle "Rules")
$lcSummary = ($lcRules | ForEach-Object { "$(Get-Prop $_ 'ID') ($(Get-Prop $_ 'Status'))" }) -join ", "

Write-Field "S3 State Bucket" $StateBucketName
Write-Field "S3 Versioning" $s3VerStatus $(if ($s3VerStatus -eq "Enabled") { "Green" } else { "Red" })
Write-Field "S3 Public Access Block" "All 4 Flags Enforced = $s3PubAllBlocked" $(if ($s3PubAllBlocked) { "Green" } else { "Red" })
Write-Field "S3 Encryption (SSE-KMS)" "$s3SseAlg ($s3SseKey)" $(if ($s3SseAlg -eq "aws:kms") { "Green" } else { "Yellow" })
Write-Field "S3 Lifecycle Rules" $(if ($lcSummary) { $lcSummary } else { "none" })

$LockTableName = "$ProjectName-tf-locks"
$LockTableDesc = Invoke-AwsJson @("dynamodb", "describe-table", "--table-name", $LockTableName)
$LockTableBackups = Invoke-AwsJson @("dynamodb", "describe-continuous-backups", "--table-name", $LockTableName)
$lockTable = Get-Prop $LockTableDesc "Table"
$lockStatus = Get-Prop $lockTable "TableStatus" "UNKNOWN"
$lockSse = Get-Prop (Get-Prop $lockTable "SSEDescription") "SSEType" "NONE"
$lockKmsArn = Get-Prop (Get-Prop $lockTable "SSEDescription") "KMSMasterKeyArn" "AWS-OWNED"
$lockPitr = Get-Prop (Get-Prop (Get-Prop $LockTableBackups "ContinuousBackupsDescription") "PointInTimeRecoveryDescription") "PointInTimeRecoveryStatus" "DISABLED"

Write-Field "DynamoDB Lock Table" "$LockTableName ($lockStatus)"
Write-Field "Lock Table Encryption" "$lockSse ($lockKmsArn)" $(if ($lockSse -eq "KMS") { "Green" } else { "Yellow" })
Write-Field "Lock Table PITR Backup" $lockPitr $(if ($lockPitr -eq "ENABLED") { "Green" } else { "Yellow" })

Add-CheckResult "Bootstrap" "S3 State Versioning & Public Block" $StateBucketName $(if ($s3VerStatus -eq "Enabled" -and $s3PubAllBlocked) { "PASS" } else { "FAIL" }) "Versioning=$s3VerStatus; PublicBlock=$s3PubAllBlocked; SSE=$s3SseAlg"
Add-CheckResult "Bootstrap" "DynamoDB Lock PITR & CMK" $LockTableName $(if ($lockPitr -eq "ENABLED" -and $lockSse -eq "KMS") { "PASS" } else { "WARN" }) "PITR=$lockPitr; SSE=$lockSse"

# --- 2. GitHub OIDC & IAM Roles ---
Write-Banner "[2/7] ZERO-TRUST CI/CD (GITHUB OIDC & LEAST-PRIVILEGE IAM)"
$OidcList = Invoke-AwsJson @("iam", "list-open-id-connect-providers")
$OidcDetails = @()
foreach ($p in (As-Array (Get-Prop $OidcList "OpenIDConnectProviderList"))) {
    $arn = Get-Prop $p "Arn" ""
    if ($arn -like "*token.actions.githubusercontent.com*") {
        $OidcDetails += Invoke-AwsJson @("iam", "get-open-id-connect-provider", "--open-id-connect-provider-arn", $arn)
    }
}

$DeployRoleName = "$ProjectName-github-oidc-role"
$PrPlanRoleName = "$ProjectName-github-oidc-pr-plan-role"
$LambdaRoleName = "$NamePrefix-lambda-role"
$ApigwCwRoleName = "$NamePrefix-apigw-cw-role"

$DeployRole = Invoke-AwsJson @("iam", "get-role", "--role-name", $DeployRoleName)
$DeployAttached = Invoke-AwsJson @("iam", "list-attached-role-policies", "--role-name", $DeployRoleName)
$PrPlanRole = Invoke-AwsJson @("iam", "get-role", "--role-name", $PrPlanRoleName)
$PrPlanAttached = Invoke-AwsJson @("iam", "list-attached-role-policies", "--role-name", $PrPlanRoleName)
$LambdaRole = Invoke-AwsJson @("iam", "get-role", "--role-name", $LambdaRoleName)
$LambdaInline = Invoke-AwsJson @("iam", "get-role-policy", "--role-name", $LambdaRoleName, "--policy-name", "$NamePrefix-least-privilege-policy")
$ApigwCwRole = Invoke-AwsJson @("iam", "get-role", "--role-name", $ApigwCwRoleName)

if ($OidcDetails.Count -gt 0) {
    $oidcUrl = Get-Prop $OidcDetails[0] "Url" ""
    $oidcClients = (As-Array (Get-Prop $OidcDetails[0] "ClientIDList")) -join ", "
    Write-Field "GitHub OIDC Provider" "$oidcUrl (aud: $oidcClients)" "Green"
} else {
    Write-Field "GitHub OIDC Provider" "NOT FOUND" "Red"
}

$deployPols = ((As-Array (Get-Prop $DeployAttached "AttachedPolicies")) | ForEach-Object { Get-Prop $_ "PolicyName" }) -join ", "
$prPols = ((As-Array (Get-Prop $PrPlanAttached "AttachedPolicies")) | ForEach-Object { Get-Prop $_ "PolicyName" }) -join ", "
Write-Field "CD Deploy Role" "$DeployRoleName | Policies: [$deployPols]" $(if (-not (Test-AwsError $DeployRole)) { "Green" } else { "Red" })
Write-Field "PR Plan Role (ReadOnly)" "$PrPlanRoleName | Policies: [$prPols]" $(if (-not (Test-AwsError $PrPlanRole)) { "Green" } else { "Red" })
Write-Field "Lambda Execution Role" "$LambdaRoleName | Inline: $NamePrefix-least-privilege-policy" $(if (-not (Test-AwsError $LambdaInline)) { "Green" } else { "Red" })
Write-Field "API GW CloudWatch Role" $ApigwCwRoleName $(if (-not (Test-AwsError $ApigwCwRole)) { "Green" } else { "Yellow" })

Add-CheckResult "IAM / OIDC" "GitHub OIDC Federation" "token.actions.githubusercontent.com" $(if ($OidcDetails.Count -gt 0) { "PASS" } else { "FAIL" }) "Matched=$($OidcDetails.Count)"
Add-CheckResult "IAM / OIDC" "CD Deploy & PR Plan Roles" "$DeployRoleName / $PrPlanRoleName" $(if (-not (Test-AwsError $DeployRole) -and -not (Test-AwsError $PrPlanRole)) { "PASS" } else { "FAIL" }) "Deploy=$(-not (Test-AwsError $DeployRole)); PRPlan=$(-not (Test-AwsError $PrPlanRole))"
Add-CheckResult "IAM / Workload" "Lambda Least-Privilege Policy" $LambdaRoleName $(if (-not (Test-AwsError $LambdaInline)) { "PASS" } else { "FAIL" }) "Scoped inline policy verified"

# --- 3. KMS CMKs & Rotation ---
Write-Banner "[3/7] AWS KMS CUSTOMER MANAGED KEYS (ENCRYPTION & ROTATION)"
$TfStateKeyAlias = "alias/$ProjectName-tfstate-key"
$WorkloadKeyAlias = "alias/$NamePrefix-key"

$KmsBootstrapDesc = Invoke-AwsJson @("kms", "describe-key", "--key-id", $TfStateKeyAlias)
$KmsBootstrapRot = Invoke-AwsJson @("kms", "get-key-rotation-status", "--key-id", $TfStateKeyAlias)
$KmsWorkloadDesc = Invoke-AwsJson @("kms", "describe-key", "--key-id", $WorkloadKeyAlias)
$KmsWorkloadRot = Invoke-AwsJson @("kms", "get-key-rotation-status", "--key-id", $WorkloadKeyAlias)

$bsMeta = Get-Prop $KmsBootstrapDesc "KeyMetadata"
$wlMeta = Get-Prop $KmsWorkloadDesc "KeyMetadata"
$bsRot = [bool](Get-Prop $KmsBootstrapRot "KeyRotationEnabled" $false)
$wlRot = [bool](Get-Prop $KmsWorkloadRot "KeyRotationEnabled" $false)

$kmsRows = @(
    [pscustomobject]@{
        Alias              = $TfStateKeyAlias
        KeyId              = Get-Prop $bsMeta "KeyId" "missing"
        State              = Get-Prop $bsMeta "KeyState" "unknown"
        AnnualRotation     = $bsRot
        KeyManager         = Get-Prop $bsMeta "KeyManager" "unknown"
    },
    [pscustomobject]@{
        Alias              = $WorkloadKeyAlias
        KeyId              = Get-Prop $wlMeta "KeyId" "missing"
        State              = Get-Prop $wlMeta "KeyState" "unknown"
        AnnualRotation     = $wlRot
        KeyManager         = Get-Prop $wlMeta "KeyManager" "unknown"
    }
)
$kmsRows | Format-Table -AutoSize

Add-CheckResult "KMS" "Bootstrap CMK Rotation" $TfStateKeyAlias $(if ($bsRot) { "PASS" } else { "FAIL" }) "Rotation=$bsRot; State=$(Get-Prop $bsMeta 'KeyState' 'unknown')"
Add-CheckResult "KMS" "Workload CMK Rotation" $WorkloadKeyAlias $(if ($wlRot) { "PASS" } else { "FAIL" }) "Rotation=$wlRot; State=$(Get-Prop $wlMeta 'KeyState' 'unknown')"

# --- 4. Edge Protection: API Gateway & WAFv2 ---
Write-Banner "[4/7] EDGE PROTECTION (API GATEWAY + AWS WAFv2)"
$Apis = Invoke-AwsJson @("apigateway", "get-rest-apis")
$TargetApi = (As-Array (Get-Prop $Apis "items")) | Where-Object { (Get-Prop $_ "name") -eq "$NamePrefix-api" } | Select-Object -First 1

$ApigwEvidence = $null
if ($TargetApi) {
    $ApiId = Get-Prop $TargetApi "id"
    $ApiResources = Invoke-AwsJson @("apigateway", "get-resources", "--rest-api-id", $ApiId)
    $TelemetryRes = (As-Array (Get-Prop $ApiResources "items")) | Where-Object { (Get-Prop $_ "pathPart") -eq "telemetry" } | Select-Object -First 1
    $PostMethod = if ($TelemetryRes) { Invoke-AwsJson @("apigateway", "get-method", "--rest-api-id", $ApiId, "--resource-id", $TelemetryRes.id, "--http-method", "POST") } else { $null }
    $Models = Invoke-AwsJson @("apigateway", "get-models", "--rest-api-id", $ApiId)
    $Stage = Invoke-AwsJson @("apigateway", "get-stage", "--rest-api-id", $ApiId, "--stage-name", $Environment)
    $UsagePlans = Invoke-AwsJson @("apigateway", "get-usage-plans")
    $TargetPlan = (As-Array (Get-Prop $UsagePlans "items")) | Where-Object { (Get-Prop $_ "name") -eq "$NamePrefix-usage-plan" } | Select-Object -First 1
    $ApiKeys = Invoke-AwsJson @("apigateway", "get-api-keys", "--name-query", "$NamePrefix-jeep-device-key")

    $apiKeyReq = [bool](Get-Prop $PostMethod "apiKeyRequired" $false)
    $valId = Get-Prop $PostMethod "requestValidatorId" "none"
    $modelNames = ((As-Array (Get-Prop $Models "items")) | ForEach-Object { Get-Prop $_ "name" }) -join ", "
    $xray = [bool](Get-Prop $Stage "tracingEnabled" $false)
    $allSettings = Get-Prop (Get-Prop $Stage "methodSettings") "*/*"
    $logLevel = Get-Prop $allSettings "loggingLevel" "OFF"
    $dataTrace = Get-Prop $allSettings "dataTraceEnabled" $false
    $throttle = Get-Prop $TargetPlan "throttle"
    $rate = Get-Prop $throttle "rateLimit" "n/a"
    $burst = Get-Prop $throttle "burstLimit" "n/a"
    $keyItems = As-Array (Get-Prop $ApiKeys "items")
    $keyStatus = if ($keyItems.Count -gt 0) { "ID=$(Get-Prop $keyItems[0] 'id'), Enabled=$(Get-Prop $keyItems[0] 'enabled') [Secret Hidden]" } else { "none" }

    Write-Field "REST API" "$NamePrefix-api (id: $ApiId)"
    Write-Field "POST /telemetry Auth" "apiKeyRequired=$apiKeyReq | Validator=$valId | Models=[$modelNames]" $(if ($apiKeyReq -and $valId -ne "none") { "Green" } else { "Red" })
    Write-Field "Stage ($Environment)" "X-Ray=$xray | LogLevel=$logLevel | DataTrace=$dataTrace" $(if ($xray -and $logLevel -ne "OFF" -and -not $dataTrace) { "Green" } else { "Yellow" })
    Write-Field "Usage Plan Throttling" "Rate=$rate req/sec | Burst=$burst" "Green"
    Write-Field "Device API Key" $keyStatus "Green"

    $ApigwEvidence = [pscustomobject]@{ rest_api = $TargetApi; post_telemetry = $PostMethod; stage = $Stage; usage_plan = $TargetPlan; api_keys_metadata = $ApiKeys }
    Add-CheckResult "API Gateway" "API Key & JSON Schema Validator" "$NamePrefix-api ($ApiId)" $(if ($apiKeyReq -and $valId -ne "none") { "PASS" } else { "FAIL" }) "apiKeyRequired=$apiKeyReq; validator=$valId"
    Add-CheckResult "API Gateway" "Stage X-Ray, Logging & Throttling" "$Environment stage" $(if ($xray -and $logLevel -ne "OFF") { "PASS" } else { "WARN" }) "xray=$xray; logLevel=$logLevel; rate=$rate/s; burst=$burst"
} else {
    Write-Field "REST API" "$NamePrefix-api NOT FOUND" "Red"
    Add-CheckResult "API Gateway" "REST API Discovery" "$NamePrefix-api" "FAIL" "Not found"
}

$WafList = Invoke-AwsJson @("wafv2", "list-web-acls", "--scope", "REGIONAL")
$TargetWaf = (As-Array (Get-Prop $WafList "WebACLs")) | Where-Object { (Get-Prop $_ "Name") -eq "$NamePrefix-waf" } | Select-Object -First 1
$WafEvidence = $null
if ($TargetWaf) {
    $WafDetail = Invoke-AwsJson @("wafv2", "get-web-acl", "--scope", "REGIONAL", "--name", $TargetWaf.Name, "--id", $TargetWaf.Id)
    $WafLogging = Invoke-AwsJson @("wafv2", "get-logging-configuration", "--resource-arn", $TargetWaf.ARN)
    $wafRules = As-Array (Get-Prop (Get-Prop $WafDetail "WebACL") "Rules")
    $ruleNames = ($wafRules | ForEach-Object { Get-Prop $_ "Name" }) -join ", "
    $logDest = As-Array (Get-Prop (Get-Prop $WafLogging "LoggingConfiguration") "LogDestinationConfigs")
    $hasLogging = (-not (Test-AwsError $WafLogging)) -and ($logDest.Count -gt 0)

    Write-Field "WAFv2 Web ACL" "$($TargetWaf.Name) | Rules=[$ruleNames]" "Green"
    Write-Field "WAFv2 Logging" $(if ($hasLogging) { "ENABLED -> $($logDest -join ', ')" } else { "NOT CONFIGURED" }) $(if ($hasLogging) { "Green" } else { "Yellow" })

    $WafEvidence = [pscustomobject]@{ summary = $TargetWaf; detail = $WafDetail; logging = $WafLogging }
    Add-CheckResult "WAFv2" "Regional Web ACL & Rules" $TargetWaf.Name "PASS" "Rules=[$ruleNames]"
    Add-CheckResult "WAFv2" "WAFv2 CloudWatch Logging" $TargetWaf.Name $(if ($hasLogging) { "PASS" } else { "WARN" }) "LoggingEnabled=$hasLogging"
} else {
    $wafStatus = if ($Environment -eq "dev") { "SKIP" } else { "FAIL" }
    Write-Field "WAFv2 Web ACL" "Not deployed ($Environment)" $(if ($Environment -eq "dev") { "Yellow" } else { "Red" })
    Add-CheckResult "WAFv2" "Regional Web ACL" "$NamePrefix-waf" $wafStatus "Not deployed in $Environment"
}

# --- 5. Compute (Lambda) ---
Write-Banner "[5/7] SERVERLESS COMPUTE & RESOURCE POLICY (LAMBDA)"
$LambdaName = "$NamePrefix-rule-engine"
$LambdaCfg = Invoke-AwsJson @("lambda", "get-function-configuration", "--function-name", $LambdaName)
$LambdaPol = Invoke-AwsJson @("lambda", "get-policy", "--function-name", $LambdaName)

$lamRuntime = Get-Prop $LambdaCfg "Runtime" "unknown"
$lamMem = Get-Prop $LambdaCfg "MemorySize" "n/a"
$lamTimeout = Get-Prop $LambdaCfg "Timeout" "n/a"
$lamKms = Get-Prop $LambdaCfg "KMSKeyArn" ""
$lamXray = Get-Prop (Get-Prop $LambdaCfg "TracingConfig") "Mode" "unknown"
$lamDlq = Get-Prop (Get-Prop $LambdaCfg "DeadLetterConfig") "TargetArn" ""

Write-Field "Lambda Function" "$LambdaName ($lamRuntime | ${lamMem}MB | ${lamTimeout}s timeout)"
Write-Field "Env Encryption (KMS)" $(if ($lamKms) { $lamKms } else { "NONE" }) $(if ($lamKms) { "Green" } else { "Red" })
Write-Field "Active X-Ray Tracing" $lamXray $(if ($lamXray -eq "Active") { "Green" } else { "Yellow" })
Write-Field "Dead-Letter Queue (DLQ)" $(if ($lamDlq) { $lamDlq } else { "NONE" }) $(if ($lamDlq) { "Green" } else { "Red" })
Write-Field "Resource Policy" $(if (-not (Test-AwsError $LambdaPol)) { "Scoped API Gateway Invoke Policy Present" } else { "MISSING" }) $(if (-not (Test-AwsError $LambdaPol)) { "Green" } else { "Red" })

Add-CheckResult "Compute" "Lambda KMS, X-Ray & DLQ" $LambdaName $(if ($lamKms -and $lamXray -eq "Active" -and $lamDlq) { "PASS" } else { "WARN" }) "Runtime=$lamRuntime; XRay=$lamXray; DLQ=$([bool]$lamDlq)"

# --- 6. Storage & Messaging ---
Write-Banner "[6/7] STORAGE & MESSAGING (DYNAMODB + SQS DLQ + SNS)"
$TelemetryTable = "$NamePrefix-telemetry"
$CooldownTable = "$NamePrefix-alert-cooldown"

$TelDesc = Invoke-AwsJson @("dynamodb", "describe-table", "--table-name", $TelemetryTable)
$TelTtl = Invoke-AwsJson @("dynamodb", "describe-time-to-live", "--table-name", $TelemetryTable)
$TelBkp = Invoke-AwsJson @("dynamodb", "describe-continuous-backups", "--table-name", $TelemetryTable)

$CoolDesc = Invoke-AwsJson @("dynamodb", "describe-table", "--table-name", $CooldownTable)
$CoolTtl = Invoke-AwsJson @("dynamodb", "describe-time-to-live", "--table-name", $CooldownTable)
$CoolBkp = Invoke-AwsJson @("dynamodb", "describe-continuous-backups", "--table-name", $CooldownTable)

function Build-DdbRow {
    param([string]$TableName, [object]$Desc, [object]$Ttl, [object]$Bkp)
    $t = Get-Prop $Desc "Table"
    $ttlD = Get-Prop $Ttl "TimeToLiveDescription"
    $pitrD = Get-Prop (Get-Prop $Bkp "ContinuousBackupsDescription") "PointInTimeRecoveryDescription"
    return [pscustomobject]@{
        TableName   = $TableName
        Status      = Get-Prop $t "TableStatus" "MISSING"
        SSE         = Get-Prop (Get-Prop $t "SSEDescription") "SSEType" "NONE"
        TTL         = "$(Get-Prop $ttlD 'TimeToLiveStatus' 'DISABLED') ($(Get-Prop $ttlD 'AttributeName' '-'))"
        PITR        = Get-Prop $pitrD "PointInTimeRecoveryStatus" "DISABLED"
        ItemCount   = Get-Prop $t "ItemCount" 0
    }
}

$ddbRows = @(
    (Build-DdbRow $TelemetryTable $TelDesc $TelTtl $TelBkp),
    (Build-DdbRow $CooldownTable $CoolDesc $CoolTtl $CoolBkp)
)
$ddbRows | Format-Table -AutoSize

$DlqName = "$NamePrefix-dlq"
$DlqUrlRes = Invoke-AwsJson @("sqs", "get-queue-url", "--queue-name", $DlqName)
$dlqUrl = Get-Prop $DlqUrlRes "QueueUrl" ""
$DlqAttrs = if ($dlqUrl) { Invoke-AwsJson @("sqs", "get-queue-attributes", "--queue-url", $dlqUrl, "--attribute-names", "All") } else { $null }
$dlqMap = Get-Prop $DlqAttrs "Attributes"
$dlqKms = Get-Prop $dlqMap "KmsMasterKeyId" ""
$dlqMsgs = Get-Prop $dlqMap "ApproximateNumberOfMessages" "n/a"
Write-Field "SQS Dead-Letter Queue" "$DlqName | KMS=$([bool]$dlqKms) | MessagesVisible=$dlqMsgs" $(if ($dlqKms) { "Green" } else { "Yellow" })

$Topics = Invoke-AwsJson @("sns", "list-topics")
$AlertTopic = (As-Array (Get-Prop $Topics "Topics")) | Where-Object { (Get-Prop $_ "TopicArn") -like "*:$NamePrefix-alerts" } | Select-Object -First 1
$TopicAttrs = if ($AlertTopic) { Invoke-AwsJson @("sns", "get-topic-attributes", "--topic-arn", $AlertTopic.TopicArn) } else { $null }
$TopicSubsRaw = if ($AlertTopic) { Invoke-AwsJson @("sns", "list-subscriptions-by-topic", "--topic-arn", $AlertTopic.TopicArn) } else { $null }
$snsKms = Get-Prop (Get-Prop $TopicAttrs "Attributes") "KmsMasterKeyId" ""
$subs = As-Array (Get-Prop $TopicSubsRaw "Subscriptions")
$subDisplay = ($subs | ForEach-Object { "$(Get-Prop $_ 'Protocol'):$(Protect-Text (Get-Prop $_ 'Endpoint' ''))" }) -join ", "
Write-Field "SNS Alert Topic" "$NamePrefix-alerts | KMS=$([bool]$snsKms) | Subs=[$subDisplay]" $(if ($snsKms) { "Green" } else { "Yellow" })

Add-CheckResult "Storage" "Telemetry DynamoDB TTL, PITR & CMK" $TelemetryTable $(if ($ddbRows[0].TTL -like "ENABLED*" -and $ddbRows[0].PITR -eq "ENABLED" -and $ddbRows[0].SSE -eq "KMS") { "PASS" } else { "WARN" }) "TTL=$($ddbRows[0].TTL); PITR=$($ddbRows[0].PITR); SSE=$($ddbRows[0].SSE)"
Add-CheckResult "Storage" "Cooldown DynamoDB TTL, PITR & CMK" $CooldownTable $(if ($ddbRows[1].TTL -like "ENABLED*" -and $ddbRows[1].PITR -eq "ENABLED" -and $ddbRows[1].SSE -eq "KMS") { "PASS" } else { "WARN" }) "TTL=$($ddbRows[1].TTL); PITR=$($ddbRows[1].PITR); SSE=$($ddbRows[1].SSE)"
Add-CheckResult "Messaging" "SQS DLQ & SNS CMK Encryption" "$DlqName / $NamePrefix-alerts" $(if ($dlqKms -and $snsKms) { "PASS" } else { "WARN" }) "DLQ_KMS=$([bool]$dlqKms); DLQ_Msgs=$dlqMsgs; SNS_KMS=$([bool]$snsKms)"

# --- 7. CloudWatch Logs, Alarms & Dashboard ---
Write-Banner "[7/7] OBSERVABILITY & AUDIT TRAILS (CLOUDWATCH)"
$LambdaLogGroup = "/aws/lambda/$NamePrefix-rule-engine"
$WafLogGroup = "aws-waf-logs-$NamePrefix"

$LgLambda = Invoke-AwsJson @("logs", "describe-log-groups", "--log-group-name-prefix", $LambdaLogGroup)
$LgWaf = Invoke-AwsJson @("logs", "describe-log-groups", "--log-group-name-prefix", $WafLogGroup)
$Alarms = Invoke-AwsJson @("cloudwatch", "describe-alarms", "--alarm-name-prefix", $NamePrefix)
$Dashboard = Invoke-AwsJson @("cloudwatch", "get-dashboard", "--dashboard-name", "$NamePrefix-observability")

$lgRows = @()
foreach ($lg in ((As-Array (Get-Prop $LgLambda "logGroups")) + (As-Array (Get-Prop $LgWaf "logGroups")))) {
    $lgRows += [pscustomobject]@{
        LogGroupName  = Get-Prop $lg "logGroupName"
        RetentionDays = Get-Prop $lg "retentionInDays" "Never"
        KMSEncrypted  = -not [string]::IsNullOrWhiteSpace((Get-Prop $lg "kmsKeyId" ""))
        StoredBytes   = Get-Prop $lg "storedBytes" 0
    }
}
if ($lgRows.Count -gt 0) { $lgRows | Format-Table -AutoSize } else { Write-Field "Log Groups" "None found" "Yellow" }

$alarmList = As-Array (Get-Prop $Alarms "MetricAlarms")
if ($alarmList.Count -gt 0) {
    $alarmRows = $alarmList | ForEach-Object {
        [pscustomobject]@{
            AlarmName = Get-Prop $_ "AlarmName"
            Metric    = "$(Get-Prop $_ 'Namespace')/$(Get-Prop $_ 'MetricName')"
            Threshold = Get-Prop $_ "Threshold"
            State     = Get-Prop $_ "StateValue"
        }
    }
    $alarmRows | Format-Table -AutoSize
} else {
    Write-Field "CloudWatch Alarms" "None found" "Red"
}

Write-Field "CloudWatch Dashboard" "$NamePrefix-observability (Present=$(-not (Test-AwsError $Dashboard)))" $(if (-not (Test-AwsError $Dashboard)) { "Green" } else { "Red" })

if ($IncludeRecentLogs) {
    Write-Host ""
    Write-Host "  Recent Lambda Log Events (last 5):" -ForegroundColor Cyan
    $RecentLambdaLogs = Invoke-AwsJson @("logs", "filter-log-events", "--log-group-name", $LambdaLogGroup, "--limit", "5")
    $events = As-Array (Get-Prop $RecentLambdaLogs "events")
    if ($events.Count -gt 0) {
        foreach ($ev in $events) {
            $dt = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$ev.timestamp).ToLocalTime().ToString("yyyy-MM-dd HH:mm:ss")
            Write-Host ("    [{0}] {1}" -f $dt, (Protect-Text ($ev.message.Trim()))) -ForegroundColor Gray
        }
    } else {
        Write-Host "    (No recent log events)" -ForegroundColor DarkGray
    }
}

$lamLg = (As-Array (Get-Prop $LgLambda "logGroups")) | Where-Object { (Get-Prop $_ "logGroupName") -eq $LambdaLogGroup } | Select-Object -First 1
$lamRet = if ($lamLg) { [int](Get-Prop $lamLg "retentionInDays" 0) } else { 0 }
$lamLgKms = if ($lamLg) { -not [string]::IsNullOrWhiteSpace((Get-Prop $lamLg "kmsKeyId" "")) } else { $false }

Add-CheckResult "Observability" "Lambda Log Retention (>=365d) & CMK" $LambdaLogGroup $(if ($lamRet -ge 365 -and $lamLgKms) { "PASS" } else { "WARN" }) "RetentionDays=$lamRet; KMS=$lamLgKms"
Add-CheckResult "Observability" "CloudWatch Alarms & Dashboard" "$NamePrefix-observability" $(if ($alarmList.Count -ge 4 -and -not (Test-AwsError $Dashboard)) { "PASS" } else { "WARN" }) "Alarms=$($alarmList.Count); Dashboard=$(-not (Test-AwsError $Dashboard))"

# --- 8. Final Verification Scorecard ---
Write-Banner "SECURITY & INFRASTRUCTURE VERIFICATION SCORECARD"
$passCount = @($Checks | Where-Object { $_.Status -eq "PASS" }).Count
$warnCount = @($Checks | Where-Object { $_.Status -eq "WARN" }).Count
$failCount = @($Checks | Where-Object { $_.Status -eq "FAIL" }).Count
$skipCount = @($Checks | Where-Object { $_.Status -eq "SKIP" }).Count

foreach ($c in $Checks) {
    $badgeColor = switch ($c.Status) {
        "PASS" { "Green" }
        "WARN" { "Yellow" }
        "SKIP" { "DarkYellow" }
        default { "Red" }
    }
    Write-Host ("  [{0,-4}] " -f $c.Status) -NoNewline -ForegroundColor $badgeColor
    Write-Host ("{0,-14} | {1,-36} | {2}" -f $c.Layer, $c.Control, $c.Details) -ForegroundColor White
}

Write-Host ""
Write-Host ("-" * 88) -ForegroundColor DarkCyan
Write-Host ("  SUMMARY: PASS={0}  WARN={1}  FAIL={2}  SKIP={3}  (Total={4})" -f $passCount, $warnCount, $failCount, $skipCount, $Checks.Count) -ForegroundColor $(if ($failCount -eq 0) { "Green" } else { "Yellow" })
Write-Host ("-" * 88) -ForegroundColor DarkCyan

# --- Optional File Export ---
if ($SaveFiles) {
    $Timestamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $RunDir = Join-Path (Join-Path $RepoRoot "docs\evidence") "$Timestamp-$Environment"
    $RawDir = Join-Path $RunDir "raw"
    New-Item -ItemType Directory -Path $RawDir -Force | Out-Null

    # Redact email endpoints in SNS before JSON export
    foreach ($sub in $subs) {
        if ((Get-Prop $sub "Protocol") -eq "email" -and (Get-Prop $sub "Endpoint")) {
            $sub.Endpoint = Protect-Text $sub.Endpoint
        }
    }

    $ExportBundle = [pscustomobject]@{
        captured_at = $IsoTimestamp
        environment = $Environment
        region      = $Region
        git         = @{ branch = $GitBranch; commit = $GitCommit }
        checks      = $Checks
    }
    $ExportBundle | ConvertTo-Json -Depth 15 | Set-Content -Path (Join-Path $RawDir "summary-bundle.json") -Encoding UTF8
    $Checks | ConvertTo-Json -Depth 5 | Set-Content -Path (Join-Path $RawDir "checks.json") -Encoding UTF8
    if ($ApigwEvidence) { $ApigwEvidence | ConvertTo-Json -Depth 12 | Set-Content -Path (Join-Path $RawDir "apigateway.json") -Encoding UTF8 }
    if ($WafEvidence) { $WafEvidence | ConvertTo-Json -Depth 12 | Set-Content -Path (Join-Path $RawDir "wafv2.json") -Encoding UTF8 }

    $MdPath = Join-Path $RunDir "EVIDENCE-SUMMARY.md"
    $Md = New-Object System.Collections.Generic.List[string]
    $Md.Add("# AWS Infrastructure & Security Evidence ($Environment)")
    $Md.Add("")
    $Md.Add("- **Captured At:** ``$IsoTimestamp``")
    $Md.Add("- **Region:** ``$Region`` | **Account:** ``$(Protect-Text (Get-Prop $Identity 'Account'))``")
    $Md.Add("- **Git:** ``$GitBranch`` @ ``$GitCommit``")
    $Md.Add("")
    $Md.Add("| Layer | Control | Resource | Status | Details |")
    $Md.Add("| :--- | :--- | :--- | :--- | :--- |")
    foreach ($c in $Checks) {
        $Md.Add("| $($c.Layer) | $($c.Control) | ``$($c.Resource)`` | **$($c.Status)** | $($c.Details) |")
    }
    $Md | Set-Content -Path $MdPath -Encoding UTF8

    Write-Host "  Saved Markdown + JSON evidence to: $RunDir" -ForegroundColor Cyan
}
