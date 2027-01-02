# STRIDE Threat Model

This document outlines the threat modeling analysis conducted for the **Smart Wildlife Safari & Adventure Safety Tracker** using the **STRIDE** methodology, mapped directly to the implemented AWS, Terraform, and CI/CD controls.

---

## 1. Trust Boundaries

* **Boundary 1 (Internet to AWS Edge):** Untrusted external network traffic from the edge simulator entering Regional **AWS WAFv2** and **Amazon API Gateway**.
* **Boundary 2 (API Gateway to Compute):** Authenticated, schema-validated `POST /telemetry` requests invoking **AWS Lambda** via `AWS_PROXY` and IAM resource policy.
* **Boundary 3 (Compute to Data/Messaging):** AWS Lambda interacting with **DynamoDB** (telemetry + cooldown), **SNS**, **SQS DLQ**, **CloudWatch Logs**, and **KMS** via a scoped IAM execution role.
* **Boundary 4 (CI/CD to AWS Control Plane):** GitHub Actions workflows authenticating via **OIDC** using split Read-Only PR Plan (`pull_request`) and Deployment (`refs/heads/main`) roles against KMS-encrypted remote state.

---

## 2. STRIDE Threat Matrix

| STRIDE Category | Affected Component | Threat Scenario | Implemented Mitigation & Verified Control |
| :--- | :--- | :--- | :--- |
| **Spoofing** | API Gateway, WAFv2 & Edge Simulator | An unauthorized actor impersonates a safari jeep and injects falsified GPS coordinates or triggers fake speed alerts. | 1. Enforced **API Key authentication** (`api_key_required = true`) over HTTPS/TLS.<br>2. **JSON Schema Request Validator** (`TelemetryPayload`) rejects missing, extra (`additionalProperties = false`), or out-of-range fields at the edge.<br>3. **AWS WAFv2** (`prod`) inspects requests with AWS Managed Rule sets before API Gateway invokes Lambda. |
| **Tampering** | Data In-Transit, DynamoDB & Remote State | Telemetry payloads are altered in transit, stored historical records are modified/deleted, or Terraform state is corrupted. | 1. Enforced **HTTPS/TLS** at API Gateway.<br>2. Encrypted both DynamoDB tables, SQS DLQ, SNS, and S3 state with **AWS KMS CMKs** (annual rotation enabled).<br>3. Restricted Lambda IAM policy to `dynamodb:PutItem` on `telemetry` (no `UpdateItem`/`DeleteItem`/`Scan`).<br>4. Enabled **PITR** and S3 **versioning** on state/lock & workload tables. |
| **Repudiation** | API Gateway, Lambda, WAFv2 & Control Plane | A driver or operator disputes speed alerts, or an administrator denies modifying cloud security configurations. | 1. Enabled **Active AWS X-Ray** across API Gateway and Lambda.<br>2. Enabled KMS-encrypted **CloudWatch Logs** (`365-day` retention) for Lambda and WAFv2 (`aws-waf-logs-*`), plus API Gateway `ERROR` execution logs (`data_trace_enabled = false`).<br>3. **AWS CloudTrail** audits control-plane IAM/OIDC/KMS calls. |
| **Information Disclosure** | DynamoDB, Logs, SNS, SQS & S3 State | Vehicle GPS location history (PII) or Terraform remote state secrets are exposed or retained indefinitely. | 1. **KMS CMK Encryption at Rest** across DynamoDB, SNS, SQS, CloudWatch Logs, and S3 state bucket.<br>2. **7-Day DynamoDB TTL (`expires_at`)** enforces automatic data minimization.<br>3. **Privacy-Preserving Logging:** Lambda omits raw `latitude`/`longitude` from CloudWatch Logs.<br>4. S3 state bucket enforces all 4 **Public Access Block** flags. |
| **Denial of Service (DoS)** | API Gateway, Lambda & Park Admin Inbox | Traffic floods cause Lambda billing spikes (Financial DoS) or repeated speed violations spam the Park Admin (Alert Fatigue). | 1. **AWS WAFv2 IP Rate-Limiting** (`300` req / 5 min per IP in `prod`).<br>2. **API Gateway Usage Plan throttling** (`prod`: `10 req/s`, burst `20`; `dev`: `5 req/s`, burst `10`).<br>3. **Atomic DynamoDB Alert Cooldown** (`300s` conditional `PutItem`) caps alerts to 1 per vehicle every 5 minutes.<br>4. **CloudWatch `4XX` Spike Alarm** (`>= 20` in `300s`) alerts on probing/abuse. |
| **Elevation of Privilege** | AWS Lambda, GitHub Actions & Supply Chain | Compromised Lambda code, malicious PRs, or vulnerable Python packages escalate privileges in AWS. | 1. **Least-Privilege Lambda IAM Role** scoped to exact resource ARNs (no wildcard `*` except required X-Ray telemetry).<br>2. **Lambda Resource Policy** scopes `lambda:InvokeFunction` solely to `POST/telemetry` of this API stage.<br>3. **Dual OIDC Roles:** PRs from same-repo branches assume **Read-Only + Lock** role; only `refs/heads/main` after passing gates assumes the scoped deploy role.<br>4. **CI/CD Gates:** Enforced **Checkov**, **Gitleaks**, **pytest**, and blocking **`pip-audit`**. |

---

## 3. Defense-in-Depth Summary

* **Perimeter Layer:** Regional AWS WAFv2 (`rate-limit-per-ip`, `AWSManagedRulesCommonRuleSet`, `AWSManagedRulesKnownBadInputsRuleSet`), API Key enforcement, Usage Plan throttling, and JSON Schema body validation.
* **Compute Layer:** Least-privilege IAM execution policy, strict input re-validation in Python, atomic DynamoDB alert cooldown, Active X-Ray tracing, and SQS DLQ fault isolation.
* **Data Layer:** Split Customer-Managed KMS keys (`tfstate_kms` & `tracker_kms`) with annual rotation, PITR backups, and automated 7-day TTL data expiration.
* **Observability Layer:** 365-day KMS-encrypted CloudWatch & WAF logs, privacy-preserving structured logging, CloudWatch Dashboard, and 4 automated Metric Alarms.
* **Supply Chain / CI/CD Layer:** Shift-left IaC scanning (**Checkov**, blocking), secret detection (**Gitleaks**), dependency CVE scanning (**`pip-audit`**, blocking), unit tests (**`pytest`**), and secretless split **GitHub OIDC** roles.
