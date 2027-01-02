# Smart Wildlife Safari & Adventure Safety Tracker (AWS Cloud & Security)

An event-driven, serverless **Cloud Infrastructure & Cloud Security Engineering** portfolio project built with **Terraform**, **AWS WAFv2**, and **GitHub Actions (OIDC)**. Inspired by cold-chain monitoring principles—where continuous telemetry and threshold alerts protect sensitive cargo—this project monitors safari jeep speed/telemetry with defense-in-depth cloud security controls, automated DevSecOps gates, and FinOps guardrails.

> **Scope Note:** This is strictly a **Cloud Infrastructure & Cloud Security** project. There is no frontend or mobile UI; telemetry is simulated via Python and verified through AWS resources, CloudWatch telemetry, unit tests, and automated evidence scripts.

---

## Architecture Overview

```mermaid
flowchart LR
    Sim["Python Telemetry Simulator<br/>(Vehicle ID, Speed, GPS)"] -->|"HTTPS POST + x-api-key"| WAF["AWS WAFv2 (Prod)<br/>(IP Rate Limit + Managed Rules)"]
    WAF --> APIGW["Amazon API Gateway<br/>(JSON Schema Validator + Usage Plan)"]
    APIGW -->|"AWS_PROXY"| Lambda["AWS Lambda (Python 3.11)<br/>(Rule Engine + X-Ray Active)"]
    Lambda -->|"PutItem (7-Day TTL)"| DDB[("DynamoDB Telemetry<br/>(CMK + PITR)")]
    Lambda -->|"Conditional PutItem (300s)"| Cool[("DynamoDB Cooldown<br/>(CMK + PITR + TTL)")]
    Lambda -->|"Speed > 40 km/h"| SNS["Amazon SNS<br/>(KMS Encrypted Alert)"]
    Lambda -.->|"On Error"| DLQ["Amazon SQS DLQ<br/>(KMS Encrypted)"]
    WAF -.->|"aws-waf-logs-*"| CW["CloudWatch Logs (365d CMK)<br/>Alarms & Dashboard"]
    Lambda -.->|"Privacy-Preserving JSON Logs"| CW
    KMS["AWS KMS CMK<br/>(Annual Rotation)"] -.-> DDB
    KMS -.-> Cool
    KMS -.-> SNS
    KMS -.-> DLQ
    KMS -.-> CW
```

---

## Key Cloud & Security Controls

* **Perimeter Defense (WAFv2 + Edge Schema Validation):** Production attaches a Regional **AWS WAFv2 Web ACL** (`rate-limit-per-ip`, `AWSManagedRulesCommonRuleSet`, `AWSManagedRulesKnownBadInputsRuleSet`) with CloudWatch WAF logging, paired with API Gateway `x-api-key` auth, Usage Plan throttling, and strict **JSON Schema (`TelemetryPayload`)** request validation.
* **Encryption Everywhere:** Dedicated Customer-Managed **AWS KMS** keys (`tfstate_kms` for bootstrap state, `tracker_kms` for workloads) with automatic annual rotation encrypt DynamoDB tables, SQS DLQ, SNS topic, Lambda environment variables, CloudWatch Log Groups, and the S3 remote state bucket.
* **Privacy by Design (Data Minimization):** DynamoDB **TTL (`expires_at`)** automatically expires telemetry after **7 days**. Lambda logs structured JSON omitting raw GPS coordinates so CloudWatch Logs never bypass the 7-day location retention boundary.
* **Alert Fatigue & Fault Resilience:** An atomic DynamoDB conditional `PutItem` enforces a **5-minute (`300s`) alert cooldown** per vehicle, while unhandled processing failures forward to a KMS-encrypted **SQS Dead-Letter Queue (DLQ)**.
* **Least-Privilege IAM & Secretless CI/CD (GitHub OIDC):** Zero static AWS credentials in GitHub. Pull requests assume a **Read-Only PR Plan role** (`pull_request` OIDC claim), while merges to `main` assume a scoped **Deploy role** (`ref:refs/heads/main`).
* **Enforced DevSecOps Pipeline:** Every PR runs `terraform fmt`/`validate`, **Checkov** (`soft_fail: false`), **Gitleaks**, `pytest` unit tests, blocking **`pip-audit`**, and a read-only `terraform plan` preview against `prod`.
* **Observability & Live Auditability:** Four CloudWatch Metric Alarms (DLQ depth, Lambda errors, API GW `5XX`, API GW `4XX` abuse spikes), an operational CloudWatch Dashboard, 365-day encrypted log retention, and a read-only PowerShell evidence capture script (`scripts/collect-aws-evidence.ps1`).

---

## Repository Structure

```text
safari-chain-tracker/
├── .github/workflows/
│   └── devsecops-ci.yml              # Enforced Checkov, Gitleaks, pytest, pip-audit, OIDC Plan & Deploy
├── docs/
│   ├── ARCHITECTURE.md               # System design, ADRs, and implemented observability controls
│   ├── THREAT_MODEL.md               # STRIDE threat matrix & defense-in-depth mapping
│   ├── VERIFICATION_EVIDENCE.md      # Screenshot & live AWS verification evidence showcase
│   └── safari-safety-tracker-hld-v2.drawio.png
├── scripts/
│   └── collect-aws-evidence.ps1      # Read-only AWS CLI evidence capture (auto-masks sensitive IDs/emails)
├── simulator/
│   ├── requirements.txt
│   └── simulate_jeep.py              # Edge telemetry & speed-violation simulator
├── src/
│   └── lambda_function.py            # Rule engine, schema validation, cooldown & DLQ handler
├── tests/
│   ├── requirements-test.txt
│   └── test_lambda.py                # Unit tests (normal telemetry, cooldown, 400 validation, DLQ fallback)
├── terraform/
│   ├── .checkov.yaml                 # Documented architectural Checkov skips
│   ├── bootstrap/                    # S3 state bucket, DynamoDB lock table, tfstate KMS, GitHub OIDC roles
│   ├── modules/safari-tracker/       # Reusable workload module (API, WAF, Compute, Storage, Security, Monitoring)
│   └── envs/
│       ├── dev/                      # Dev environment (enable_waf=false for FinOps)
│       └── prod/                     # Prod environment (enable_waf=true, managed via CD)
├── .gitignore
└── README.md
```

---

## Iterative Build & Hardening Journey

Built incrementally across feature and hardening branches, verified at each milestone:

1. **`feat/storage-foundation`:** KMS CMK + DynamoDB telemetry table with 7-day TTL and PITR.
2. **`feat/compute-alerting` & `feat/dynamodb-cooldown`:** Lambda rule engine, SNS alert topic, SQS DLQ, least-privilege IAM, and atomic 300s alert-cooldown DynamoDB table.
3. **`feat/api-gateway-security` & `feat/waf-apigw-validator`:** API Gateway endpoint, API key auth, Usage Plan throttling, JSON Schema request body validator, and Regional AWS WAFv2 Web ACL.
4. **`feat/lambda-xray`, `feat/kms-logs-retention`, & `feat/cloudwatch-alarms`:** Active X-Ray tracing, KMS-encrypted log groups, CloudWatch Metric Alarms (DLQ/Lambda/5XX/4XX), and observability dashboard.
5. **`feat/oidc-remote-state` & `ci/devsecops-pipeline`:** Encrypted S3 state backend, DynamoDB lock table, and secretless GitHub OIDC deployment.
6. **`ci/hardening-oidc`:** Enforced Checkov (`soft_fail: false`), `pip-audit`, `pytest`, split Read-Only PR Plan OIDC role, WAFv2 CloudWatch logging, API Gateway `ERROR` execution logging, 365-day log retention, and bootstrap PITR/CMK hardening.
7. **`docs/architecture-threat-evidence`:** Aligned architecture, STRIDE threat model, and live verification evidence documentation.

---

## FinOps & Cost Optimization

This architecture is engineered around **serverless, pay-per-use primitives** to eliminate idle infrastructure expenses during non-operating hours (e.g., nighttime when safari parks are closed).

### Estimated Monthly Production Cost (`ap-south-1` / Mumbai — Pure On-Demand)
*Baseline workload: 50 active safari jeeps transmitting telemetry every 10 seconds for 8 hours/day (~4.32 million requests/month), calculated without AWS Free Tier discounts:*

| AWS Service | Usage Assumption | Pricing Model | Estimated Monthly Cost (USD) |
| :--- | :--- | :--- | :--- |
| **Amazon API Gateway** | 4.32M REST API requests (no cache cluster) | $3.50 per million requests | **$15.12** |
| **AWS KMS (CMK)** | 1 workload CMK + 4.32M cryptographic API calls | $1.00/key + $0.03 per 10,000 requests | **$13.96** |
| **AWS WAFv2 (Prod only)** | 1 Regional Web ACL + 3 rules + 4.32M requests | $5.00/ACL + $1.00/rule + $0.60/1M req | **~$10.59** |
| **Amazon DynamoDB** | 4.32M On-Demand Write Request Units (< 1 GB storage) | $1.25 per million write units | **$5.40** |
| **AWS Lambda** | 4.32M invocations (128 MB memory, 100 ms avg duration) | $0.20/1M requests + $0.00001667/GB-sec | **$1.76** |
| **CloudWatch, SNS & SQS** | `ERROR`-only execution logs, WAF/Lambda logs, ~500 alerts | Free Tier / Pay-per-request | **~$0.50** |
| **Total Estimated Cost** | **Full Production Scale (50 Active Jeeps)** | **100% On-Demand** | **~$47.33 / month** |

### FinOps & Cost Optimization Decisions
* **Zero Idle Compute & Storage:** **AWS Lambda** and **DynamoDB (`PAY_PER_REQUEST`)** avoid 16+ hours/day of idle EC2/RDS charges.
* **Environment-Scoped WAF (`dev` vs `prod`):** `prod` enforces Regional WAFv2 (`enable_waf = true`), while `dev` disables WAF (`enable_waf = false`) to save ~$8+/month in non-production while retaining API Gateway Usage Plan throttling and JSON Schema validation.
* **CloudWatch WAF Logging (No Firehose):** WAFv2 logs directly to a KMS-encrypted CloudWatch Log Group (`aws-waf-logs-*`), avoiding Kinesis Data Firehose minimum charges while staying inside AWS Free Tier for low-volume traffic.
* **Error-Only API Gateway Execution Logs & No Cache Cluster:** `logging_level = "ERROR"` captures failures without `200 OK` ingestion bloat, and API Gateway caching is disabled (~$14.40+/month saved) for write-only `POST /telemetry` traffic.
* **NAT Gateway Avoidance:** Stateless Lambda functions reach DynamoDB, SNS, SQS, and KMS over TLS-encrypted AWS endpoints, saving **~$32+/month** in NAT Gateway charges.

---

## Challenges & Engineering Troubleshooting Log

Real-world cloud and security issues encountered and resolved during the build:

1. **DynamoDB KMS Envelope Encryption Permission (`AccessDeniedException`)**
   * **Issue:** Lambda `PutItem` against the KMS-encrypted DynamoDB table failed with `not authorized to perform: kms:Decrypt`, and PR `terraform plan` state locking required KMS permissions once `tf_locks` was CMK-encrypted.
   * **Root Cause:** DynamoDB envelope encryption requires `kms:Decrypt` and `kms:GenerateDataKey*` even for write operations (`PutItem`).
   * **Resolution:** Scoped both the Lambda execution role and the PR Plan OIDC lock policy (`pr_plan_state_lock`) strictly to the required KMS actions on their respective CMK ARNs.

2. **AWS Account Lambda Concurrency Quota Limit (`InvalidParameterValueException`)**
   * **Issue:** Setting `reserved_concurrent_executions = 10` failed during `terraform apply` because accounts with a total concurrency quota of 10 must keep at least 10 unreserved executions.
   * **Resolution:** Removed function-level reserved concurrency and enforced abuse/DoS protection upstream via **API Gateway Usage Plan throttling** (`rate_limit = 10/sec`, `burst_limit = 20`) and **AWS WAFv2 IP rate-limiting**.

3. **GitHub OIDC Authentication Rejection (`Not authorized to perform sts:AssumeRoleWithWebIdentity`)**
   * **Issue:** GitHub Actions failed to assume the deployment role via OIDC even with the repository name in the trust policy.
   * **Root Cause:** Inspecting **AWS CloudTrail** (`LookupEvents`) showed GitHub OIDC embeds numeric account/repository IDs in the `sub` claim (`repo:Ashan-Dissanayake@<id>/Safari-Chain-Tracker@<id>:ref:refs/heads/main`).
   * **Resolution:** Updated the IAM trust policy `StringLike` condition to `repo:Ashan-Dissanayake*/Safari-Chain-Tracker*:ref:refs/heads/main` (and `:pull_request` for the read-only PR plan role).

4. **Checkov Enforcement & AWS Runtime Dependencies (`ci/hardening-oidc`)**
   * **Issue:** Enabling Checkov `soft_fail: false` surfaced 11 findings; naive fixes (like API Gateway execution logging without an account role or WAF KMS encryption without updating the KMS log-group condition) would break `terraform apply`.
   * **Resolution:** Remediated 7 findings cleanly in Terraform (including `aws_api_gateway_account` via inline `iam:PutRolePolicy` and expanding `tracker_kms` `ArnEquals` for `aws-waf-logs-*`) and documented 4 architectural/FinOps inline skips (`CKV2_AWS_51`, `CKV2_AWS_29`, `CKV2_AWS_77`, `CKV_AWS_225`).

5. **Versioned S3 State Bucket Cleanup (`BucketNotEmpty`)**
   * **Issue:** `terraform destroy` failed on a versioned remote state bucket due to retained object versions and delete markers.
   * **Resolution:** Purged object versions/delete markers via AWS CLI (`s3api list-object-versions`) and added a 30-day noncurrent version expiration lifecycle rule in `backend-bootstrap.tf`.

---

## Quick Start & Verification

### 1. Run Local Unit Tests & Terraform Validation
```bash
pip install -r tests/requirements-test.txt
pytest -v tests/

cd terraform
terraform fmt -check -recursive
for dir in bootstrap modules/safari-tracker envs/dev envs/prod; do
  terraform -chdir="$dir" init -backend=false
  terraform -chdir="$dir" validate
done
```

### 2. Provision Bootstrap & Production Infrastructure
1. Apply the one-time remote state & OIDC bootstrap layer:
   ```bash
   cd terraform/bootstrap
   terraform init
   terraform apply
   ```
2. Deploy `prod` via GitHub Actions OIDC on merge to `main` (or locally in `terraform/envs/prod` with `-var="admin_email=your-email@example.com"`).
3. Confirm the **Amazon SNS** subscription email in your inbox.

### 3. Simulate Telemetry & Capture Live AWS Evidence
```bash
# Run edge telemetry simulator
cd simulator
pip install -r requirements.txt
python simulate_jeep.py
```
```powershell
# Capture sanitized live AWS infrastructure & security evidence in PowerShell
.\scripts\collect-aws-evidence.ps1 -Environment prod
```

See [docs/VERIFICATION_EVIDENCE.md](docs/VERIFICATION_EVIDENCE.md) for pipeline, runtime, and live AWS console verification evidence.
