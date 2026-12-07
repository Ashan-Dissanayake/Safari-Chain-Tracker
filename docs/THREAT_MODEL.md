# STRIDE Threat Model

This document outlines the threat modeling analysis conducted during the design phase of the **Smart Wildlife Safari & Adventure Safety Tracker** using the **STRIDE** methodology.

---

## 1. Trust Boundaries

* **Boundary 1 (Internet to AWS Edge):** Untrusted external network traffic from the edge simulator entering Amazon API Gateway.
* **Boundary 2 (API Gateway to Compute):** Authenticated API requests invoking the AWS Lambda execution environment.
* **Boundary 3 (Compute to Data/Messaging):** AWS Lambda interacting with DynamoDB, SNS, SQS, and KMS via IAM role permissions.
* **Boundary 4 (CI/CD to AWS Control Plane):** GitHub Actions pipelines assuming IAM roles to provision infrastructure.

---

## 2. STRIDE Threat Matrix

| STRIDE Category | Affected Component | Threat Scenario | Mitigation & Implemented Control |
| :--- | :--- | :--- | :--- |
| **Spoofing** | API Gateway & Edge Simulator | An unauthorized actor impersonates a safari jeep and injects falsified GPS coordinates or fake speed alerts. | Enforced **API Key authentication** (`api_key_required = true`) via API Gateway Usage Plans over HTTPS. |
| **Tampering** | Data In-Transit & DynamoDB | Telemetry payloads are altered in transit (MITM), or stored historical records are modified or deleted. | 1. Enforced **HTTPS/TLS** on API Gateway.<br>2. Encrypted DynamoDB at rest with **AWS KMS CMK**.<br>3. Restricted Lambda IAM role to `dynamodb:PutItem` only (no `UpdateItem` or `DeleteItem`). |
| **Repudiation** | API Gateway, Lambda & Control Plane | A driver denies speeding, or an administrator denies modifying infrastructure security rules. | Enabled **AWS CloudWatch Logs** for Lambda execution traces with server-side timestamps, and **AWS CloudTrail** for control-plane API auditing. |
| **Information Disclosure** | DynamoDB, SNS, SQS & S3 State | Sensitive real-time vehicle location data (PII) or Terraform state files are exposed to unauthorized parties. | 1. **KMS Encryption at Rest** across DynamoDB, SNS, SQS, and S3 state bucket.<br>2. **7-Day DynamoDB TTL** for automatic data minimization.<br>3. Blocked all public access on the S3 remote state bucket. |
| **Denial of Service (DoS)** | API Gateway & AWS Lambda | Flood of automated requests degrades service availability or triggers unexpected cloud billing spikes (Financial DoS). | 1. Configured **API Gateway Usage Plan throttling** (`rate_limit = 10/sec`, `burst_limit = 20`).<br>2. Set Lambda `reserved_concurrent_executions = 10` to cap maximum resource consumption. |
| **Elevation of Privilege** | AWS Lambda & GitHub Actions | A vulnerability in the Lambda function or CI/CD workflow allows lateral movement across the AWS account. | 1. Applied **Principle of Least Privilege** to the Lambda IAM execution policy (explicit resource ARNs, zero `*` actions).<br>2. Scoped **GitHub OIDC** trust policy strictly to the `main` branch of this specific repository. |

---

## 3. Defense-in-Depth Summary

* **Perimeter Layer:** API Key enforcement and request throttling at API Gateway.
* **Compute Layer:** Scoped IAM execution roles, reserved concurrency limits, and SQS Dead-Letter Queue (DLQ) for fault isolation.
* **Data Layer:** Customer-managed KMS encryption with key rotation and automated 7-day TTL expiration.
* **Supply Chain / CI/CD Layer:** Shift-left IaC scanning (**Checkov**), secret detection (**Gitleaks**), and secretless **OIDC** deployments.
