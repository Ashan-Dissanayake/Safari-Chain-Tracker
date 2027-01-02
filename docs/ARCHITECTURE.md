# System Architecture & Design Decisions

## 1. High-Level Cloud Architecture

```mermaid
flowchart LR
    classDef edge fill:#f9f9f9,stroke:#333,stroke-width:2px;
    classDef security fill:#ffe6e6,stroke:#cc0000,stroke-width:2px;
    classDef compute fill:#e6f2ff,stroke:#0066cc,stroke-width:2px;
    classDef storage fill:#e6ffe6,stroke:#009933,stroke-width:2px;
    classDef notify fill:#fff5e6,stroke:#ff8000,stroke-width:2px;
    classDef obs fill:#f3e8ff,stroke:#7e22ce,stroke-width:2px;

    subgraph Edge ["1. Edge / Client Simulation"]
        Sim["Python Telemetry Simulator<br/>(Vehicle ID, Speed, GPS)"]:::edge
    end

    subgraph SecurityEdge ["2. Perimeter & API Security"]
        WAF["Regional AWS WAFv2 (Prod)<br/>(IP Rate Limit + Managed Rules)"]:::security
        APIGW["Amazon API Gateway<br/>(API Key + JSON Schema + Usage Plan)"]:::compute
    end

    subgraph CoreProcessing ["3. Processing & Rule Engine"]
        Lambda["AWS Lambda (Python 3.11)<br/>(Rule Engine + X-Ray Active)"]:::compute
        KMS["AWS KMS CMK<br/>(Annual Rotation)"]:::security
        IAM["IAM Least-Privilege Role"]:::security
    end

    subgraph DataAlert ["4. Storage, Resilience & Alerting"]
        DDB[("DynamoDB Telemetry<br/>(CMK + PITR + 7-Day TTL)")]:::storage
        Cool[("DynamoDB Alert Cooldown<br/>(CMK + PITR + 300s TTL)")]:::storage
        DLQ["Amazon SQS DLQ<br/>(KMS Encrypted)"]:::compute
        SNS["Amazon SNS<br/>(KMS Encrypted Alerts)"]:::notify
        Admin["Park Admin Email"]:::edge
    end

    subgraph Observability ["5. Monitoring & Audit Trails"]
        CWLogs["CloudWatch Logs (365-Day CMK)<br/>/aws/lambda/* & aws-waf-logs-*"]:::obs
        Alarms["CloudWatch Alarms & Dashboard<br/>(DLQ, Lambda Errors, 4XX, 5XX)"]:::obs
    end

    Sim -->|"HTTPS POST + x-api-key"| WAF
    WAF --> APIGW
    APIGW -->|"AWS_PROXY"| Lambda
    IAM -.->|"Scoped Permissions"| Lambda
    KMS -.->|"Encrypts"| DDB
    KMS -.->|"Encrypts"| Cool
    KMS -.->|"Encrypts"| SNS
    KMS -.->|"Encrypts"| DLQ
    KMS -.->|"Encrypts"| CWLogs

    Lambda -->|"PutItem (7d TTL)"| DDB
    Lambda -->|"Conditional PutItem"| Cool
    Lambda -->|"Speed > 40 km/h"| SNS
    Lambda -.->|"On Error"| DLQ
    SNS -->|"Instant Alert"| Admin
    WAF -.->|"WAF Logs"| CWLogs
    Lambda -.->|"Privacy-Preserving JSON Logs"| CWLogs
    CWLogs -.-> Alarms
```

> Reference diagram image: [safari-safety-tracker-hld-v2.drawio.png](safari-safety-tracker-hld-v2.drawio.png)

---

## 2. End-to-End Data Flow

1. **Perimeter Inspection (`WAFv2` + `API Gateway`):** Telemetry `POST /telemetry` requests over HTTPS/TLS first pass through **Regional AWS WAFv2** (`prod`), which blocks per-IP floods (`300` req / 5 min) and common/known-bad payloads (`AWSManagedRulesCommonRuleSet`, `AWSManagedRulesKnownBadInputsRuleSet`).
2. **Edge Authentication & Schema Enforcement:** **API Gateway** verifies `x-api-key`, applies Usage Plan throttling (`prod`: 10 req/s, burst 20; `dev`: 5 req/s, burst 10), and validates the JSON body against the `TelemetryPayload` schema (`vehicle_id` 1–64 chars, `speed` 0–200, `latitude` -90..90, `longitude` -180..180, `additionalProperties = false`).
3. **Rule Evaluation & Persistence (`AWS Lambda`):** The Python 3.11 Lambda function re-validates the payload, calculates a 7-day `expires_at` timestamp (`604800s`), and writes the telemetry item to **DynamoDB** (`PutItem`).
4. **Cooldown-Gated Alerting (`DynamoDB` + `SNS`):** When `speed > 40.0 km/h`, Lambda executes a conditional `PutItem` against the **Alert Cooldown** table (`ConditionExpression: attribute_not_exists(vehicle_id) OR expires_at < :now`) to guarantee at most one **Amazon SNS** email alert per vehicle every **300 seconds**.
5. **Fault Isolation & Observability:** Unhandled backend errors are forwarded to the KMS-encrypted **SQS DLQ**, triggering the `dlq-depth-alarm`. Lambda emits Active **X-Ray** traces and privacy-preserving structured JSON logs (without raw GPS coordinates) into 365-day KMS-encrypted **CloudWatch Logs**.

---

## 3. Infrastructure Layering (Bootstrap vs. Reusable Module vs. Environments)

* **`terraform/bootstrap/`:** Isolated root layer managing the S3 remote state bucket (`safari-tfstate-eco-friendly-safari`), DynamoDB state lock table (`safari-safety-tracker-tf-locks`), dedicated `tfstate_kms` CMK, and GitHub OIDC identity provider + IAM roles. Applied manually by an administrator so workload deployments cannot self-modify CI/CD trust policies.
* **`terraform/modules/safari-tracker/`:** Reusable workload module encapsulating API Gateway (`api.tf`), WAFv2 (`waf.tf`), Lambda/SNS (`compute.tf`), DynamoDB/SQS (`storage.tf`), KMS/IAM (`security.tf`), and CloudWatch Alarms/Dashboard (`monitoring.tf`).
* **`terraform/envs/{dev,prod}/`:** Thin environment roots pointing to separate S3 state keys (`dev/terraform.tfstate` vs. `prod/terraform.tfstate`) with environment-tuned guardrails (`enable_waf = false` in `dev` for FinOps; `enable_waf = true` and `manage_apigw_account = true` in `prod`).

---

## 4. Key Architecture Decision Records (ADRs)

| Decision Area | Selected Control / Service | Rationale & Trade-offs |
| :--- | :--- | :--- |
| **Compute Layer** | **AWS Lambda (Python 3.11)** | Safari parks have daytime burst traffic and zero traffic overnight; serverless scales automatically with zero idle cost compared to EC2/ECS. |
| **Database & Cooldown** | **Amazon DynamoDB (`PAY_PER_REQUEST`)** | Handles burst writes without capacity planning. Built-in **TTL** enforces 7-day data minimization, and conditional `PutItem` implements distributed alert cooldown without Redis/ElastiCache cost. |
| **Edge Security** | **AWS WAFv2 + API Gateway Schema Model** | Rejects malformed payloads and IP abuse at the AWS edge before Lambda is invoked, protecting downstream compute and FinOps budgets. `dev` disables WAF to save ~$8+/mo. |
| **Encryption** | **Split AWS KMS CMKs (Annual Rotation)** | Decouples `tfstate_kms` (remote state + locks) from `tracker_kms` (workload data + logs) with explicit least-privilege key policies (`ArnEquals` scoped to specific log-group ARNs). |
| **CI/CD Authentication** | **Dual GitHub OIDC Roles** | Eliminates static IAM keys. PRs use a **Read-Only PR Plan** role (`pull_request`), while only merges to `main` can assume the scoped **Deploy** role (`ref:refs/heads/main`). |
| **API GW Caching / mTLS** | **Explicitly Omitted (`#checkov:skip`)** | `POST /telemetry` is write-only ingestion (caching disabled, saving ~$14.40+/mo), and `AWS_PROXY` to Lambda authenticates via IAM `aws_lambda_permission` rather than HTTP backend mTLS client certs. |

---

## 5. Implemented Observability & Audit Controls

All core observability and security-monitoring controls are active in `terraform/modules/safari-tracker/`:

1. **Proactive CloudWatch Metric Alarms (`monitoring.tf`):**
   * **SQS DLQ Depth (`dlq-depth-alarm`):** Fires when `ApproximateNumberOfMessagesVisible >= 1` (`60s` period), ensuring zero silent telemetry drops.
   * **Lambda Errors (`lambda-errors-alarm`):** Fires when `Errors >= 1` (`60s` period).
   * **API Gateway `5XX` (`apigw-5xx-alarm`):** Fires on any backend/integration `5XXError` (`60s` period).
   * **API Gateway `4XX` Abuse Spike (`apigw-4xx-spike-alarm`):** Fires when `4XXError >= 20` within `300s` to detect invalid API key brute-force or schema-probing spikes.
   * **Operational Dashboard:** `<prefix>-observability` tracks API Gateway `Count`/`4XX`/`5XX` alongside Lambda `Invocations`/`Errors` and SQS DLQ depth.
2. **Privacy-Preserving & Encrypted Logging (`compute.tf`, `waf.tf`, `api.tf`):**
   * Lambda logs structured JSON (`event`, `request_id`, `vehicle_id`, `speed_violation`, `alert_sent`, `cooldown_suppressed`) while **intentionally omitting raw latitude/longitude**.
   * Both `/aws/lambda/<prefix>-rule-engine` and `aws-waf-logs-<prefix>` use **KMS CMK encryption** and **365-day retention** (satisfying `CKV_AWS_338` and `CKV2_AWS_31`).
   * API Gateway stage enables Active X-Ray tracing, CloudWatch metrics, and `ERROR`-only execution logging (`data_trace_enabled = false` to prevent request-body leakage into logs).
3. **Future Enterprise Enhancement (Optional):**
   * Route infrastructure/security CloudWatch alarms to a dedicated **SecOps SNS Topic** separate from the Park Admin speeding alert topic.
