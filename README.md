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
