# Smart Wildlife Safari & Adventure Safety Tracker (AWS Cloud & Security)

An event-driven, serverless **Cloud Infrastructure & Cloud Security Engineering** portfolio project built with **Terraform** and **GitHub Actions (OIDC)**. Inspired by cold-chain monitoring principles—where continuous telemetry and threshold alerts protect sensitive cargo—this project monitors safari jeep speed/telemetry with security-by-design controls.

> **Scope Note:** This is strictly a **Cloud Infrastructure & Cloud Security** project. There is no frontend or mobile UI; telemetry is simulated via Python and verified through AWS resources, logs, and alerts.

---

## Architecture Overview

```mermaid
flowchart LR
    Sim["Python Telemetry Simulator<br/>(GPS, Speed, Vehicle ID)"] -->|"HTTPS POST + API Key"| APIGW["Amazon API Gateway<br/>(Throttling & API Key)"]
    APIGW -->|"Invoke"| Lambda["AWS Lambda<br/>(Speed Rule Engine)"]
    Lambda -->|"PutItem (7-Day TTL)"| DDB[("Amazon DynamoDB<br/>(KMS Encrypted)")]
    Lambda -->|"Speed > 40 km/h"| SNS["Amazon SNS<br/>(Email Alert)"]
    Lambda -.->|"On Failure"| DLQ["Amazon SQS DLQ"]
    KMS["AWS KMS CMK<br/>(Key Rotation)"] -.-> DDB
    KMS -.-> SNS
    KMS -.-> DLQ
```

---

## Key Cloud & Security Controls

* **Encryption Everywhere:** Customer-managed **AWS KMS** keys with automatic rotation protect stored telemetry and notifications; all transport uses HTTPS/TLS.
* **Privacy by Design (Data Minimization):** DynamoDB **TTL (Time-To-Live)** automatically expires records after **7 days**.
* **Least Privilege IAM:** Lambda execution role is scoped to specific actions (`dynamodb:PutItem`, `sns:Publish`, `sqs:SendMessage`, scoped KMS permissions) rather than wildcard (`*`) access.
* **Abuse & DoS Guardrails:** API Gateway enforces API keys and rate/burst limits, paired with Lambda reserved concurrency and an SQS Dead-Letter Queue (DLQ).
* **Secretless CI/CD (GitHub OIDC):** GitHub Actions authenticates to AWS via OIDC short-lived tokens (no static `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` stored in GitHub).
* **Encrypted Remote State:** Terraform state is stored in a versioned, private, KMS-encrypted S3 bucket with a DynamoDB state lock table.

---

## Repository Structure

```text
safari-chain-tracker/
├── .github/workflows/devsecops-ci.yml
├── docs/
│   ├── ARCHITECTURE.md
│   └── THREAT_MODEL.md
├── simulator/
│   ├── requirements.txt
│   └── simulate_jeep.py
├── src/
│   └── lambda_function.py
├── terraform/
│   ├── backend-bootstrap.tf
│   ├── main.tf
│   ├── variables.tf
│   ├── oidc.tf
│   ├── security.tf
│   ├── storage.tf
│   ├── compute.tf
│   ├── api.tf
│   └── outputs.tf
├── .gitignore
└── README.md
```

---

## Iterative Build Approach (TDD / Incremental)

Built incrementally across feature branches and verified at each step before moving forward:

1. **`feat/storage-foundation`:** KMS key + DynamoDB table with TTL (`terraform plan` / `apply` verified).
2. **`feat/compute-alerting`:** Lambda rule engine + SNS alert topic + SQS DLQ + least-privilege IAM.
3. **`feat/api-gateway-security`:** API Gateway endpoint, API key auth, throttling, and Python simulator tests.
4. **`feat/oidc-remote-state`:** Encrypted S3 state backend + DynamoDB lock table + GitHub OIDC role.
5. **`ci/devsecops-pipeline`:** Checkov IaC scan, Gitleaks secret scan, and OIDC-based deployment.

---

---

## FinOps & Cost Optimization

This architecture is engineered around **serverless, pay-per-use primitives** to eliminate idle infrastructure expenses during non-operating hours (e.g., nighttime when safari parks are closed).

### Estimated Monthly Production Cost (`ap-south-1` / Mumbai — Pure On-Demand)
*Baseline workload: 50 active safari jeeps transmitting telemetry every 10 seconds for 8 hours/day (~4.32 million requests/month), calculated without AWS Free Tier discounts:*

| AWS Service | Usage Assumption | Pricing Model | Estimated Monthly Cost (USD) |
| :--- | :--- | :--- | :--- |
| **Amazon API Gateway** | 4.32M REST API requests | $3.50 per million requests | **$15.12** |
| **AWS KMS (CMK)** | 1 Customer Managed Key + 4.32M cryptographic API calls | $1.00/key + $0.03 per 10,000 requests | **$13.96** |
| **Amazon DynamoDB** | 4.32M On-Demand Write Request Units (< 1 GB storage) | $1.25 per million write units | **$5.40** |
| **AWS Lambda** | 4.32M invocations (128 MB memory, 100 ms avg duration) | $0.20/1M requests + $0.00001667/GB-sec | **$1.76** |
| **Amazon SNS & SQS** | ~500 email alerts/month + minimal DLQ traffic | Pay-per-request | **$0.01** |
| **Total Estimated Cost** | **Full Production Scale (50 Active Jeeps)** | **100% On-Demand** | **~$36.25 / month** |

### FinOps & Cost Optimization Decisions
* **Zero Idle Compute & Storage:** Utilized **AWS Lambda** and **DynamoDB On-Demand (`PAY_PER_REQUEST`)** rather than provisioned EC2 instances or RDS databases, eliminating 16+ hours/day of idle runtime charges.
* **Automated Data Lifecycle (DynamoDB TTL):** Enforced a **7-day Time-To-Live (TTL)** policy so expired telemetry items are purged automatically at zero additional write cost, preventing unbounded storage growth.
* **NAT Gateway Avoidance:** Kept stateless Lambda functions outside a custom VPC since all downstream integrations (DynamoDB, SNS, KMS) occur over TLS-encrypted AWS public endpoints, saving **~$32+/month** in NAT Gateway hourly and data-processing fees.

---

## Challenges & Engineering Troubleshooting Log

Real-world cloud and security issues encountered and resolved during the iterative build:

1. **DynamoDB KMS Envelope Encryption Permission (`AccessDeniedException`)**
   * **Issue:** When testing Lambda `PutItem` against the KMS-encrypted DynamoDB table, execution failed with `not authorized to perform: kms:Decrypt`.
   * **Root Cause:** Even for write-only operations (`PutItem`), DynamoDB requires `kms:Decrypt` alongside `kms:GenerateDataKey` to verify and unwrap the data encryption key during envelope encryption.
   * **Resolution:** Scoped the Lambda IAM execution policy to explicitly allow `kms:Encrypt`, `kms:Decrypt`, and `kms:GenerateDataKey` strictly on the CMK ARN.

2. **AWS Account Lambda Concurrency Quota Limit (`InvalidParameterValueException`)**
   * **Issue:** Setting `reserved_concurrent_executions = 10` failed during `terraform apply` because new/free-tier accounts have a default total concurrency quota of 10 and AWS mandates leaving at least 10 unreserved executions.
   * **Resolution:** Removed function-level reserved concurrency and enforced abuse/DoS protection upstream via **API Gateway Usage Plan throttling** (`rate_limit = 10/sec`, `burst_limit = 20`).

3. **GitHub OIDC Authentication Rejection (`Not authorized to perform sts:AssumeRoleWithWebIdentity`)**
   * **Issue:** GitHub Actions failed to assume the AWS IAM deployment role via OIDC even with the correct repository name.
   * **Root Cause:** Querying **AWS CloudTrail** (`LookupEvents`) revealed that GitHub's enhanced OIDC security embeds immutable numeric account and repository IDs into the `sub` claim (`repo:Ashan-Dissanayake@109360421/Safari-Chain-Tracker@1487226000:ref:refs/heads/main`).
   * **Resolution:** Updated the IAM trust policy `StringLike` condition to `repo:Ashan-Dissanayake*/Safari-Chain-Tracker*:ref:refs/heads/main` and added a Terraform `lifecycle { ignore_changes = [assume_role_policy] }` block to prevent drift.

4. **Versioned S3 State Bucket Cleanup (`BucketNotEmpty`)**
   * **Issue:** `terraform destroy` failed to delete the remote state S3 bucket due to active object versioning.
   * **Resolution:** Used AWS CLI (`s3api list-object-versions` and `delete-object`) to purge all historical state versions and delete markers prior to removing the bucket.

---

## Quick Start (Local Bootstrap)

1. Initialize and apply base resources (with S3 backend commented out on first bootstrap if needed):
   ```bash
   cd terraform
   terraform init
   terraform apply -var="admin_email=your-email@example.com"
   ```
2. Confirm the **Amazon SNS** email subscription sent to your inbox.
3. Run the telemetry simulator:
   ```bash
   cd ../simulator
   pip install -r requirements.txt
   python simulate_jeep.py
   ```
4. Clean up all AWS resources when finished to avoid ongoing charges:
   ```bash
   cd ../terraform
   terraform destroy -var="admin_email=your-email@example.com"
   ```
