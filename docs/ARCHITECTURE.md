# System Architecture & Design Decisions

## 1. High-Level Cloud Architecture

```mermaid
flowchart LR
    classDef edge fill:#f9f9f9,stroke:#333,stroke-width:2px;
    classDef security fill:#ffe6e6,stroke:#cc0000,stroke-width:2px;
    classDef compute fill:#e6f2ff,stroke:#0066cc,stroke-width:2px;
    classDef storage fill:#e6ffe6,stroke:#009933,stroke-width:2px;
    classDef notify fill:#fff5e6,stroke:#ff8000,stroke-width:2px;

    subgraph Edge ["1. Edge / Client Simulation"]
        Sim["Python Telemetry Simulator<br/>(GPS, Speed, Vehicle ID)"]:::edge
    end

    subgraph SecurityEdge ["2. Perimeter & API Security"]
        APIGW["Amazon API Gateway<br/>(HTTPS / TLS + API Key + Throttling)"]:::compute
    end

    subgraph CoreProcessing ["3. Processing & Rule Engine"]
        Lambda["AWS Lambda<br/>(Speed Rule Engine)"]:::compute
        KMS["AWS KMS<br/>(Customer Managed Keys)"]:::security
        IAM["IAM Least Privilege Role"]:::security
    end

    subgraph DataAlert ["4. Storage & Alerting"]
        DDB[("Amazon DynamoDB<br/>(Encrypted + 7-Day TTL)")]:::storage
        DLQ["Amazon SQS (DLQ)<br/>(Failed Events)"]:::compute
        SNS["Amazon SNS<br/>(Email Alerts)"]:::notify
        Admin["Park Admin Email"]:::edge
    end

    Sim -->|"HTTPS POST (JSON)"| APIGW
    APIGW -->|"Invoke"| Lambda
    IAM -.->|"Permissions"| Lambda
    KMS -.->|"Encrypts Data"| DDB
    KMS -.->|"Encrypts Topic"| SNS
    KMS -.->|"Encrypts Queue"| DLQ

    Lambda -->|"PutItem (Write-Only)"| DDB
    Lambda -->|"Speed > 40 km/h"| SNS
    Lambda -.->|"On Error"| DLQ
    SNS -->|"Instant Alert"| Admin
```

---

## 2. End-to-End Data Flow

1. **Telemetry Ingestion:** The edge simulator sends JSON payloads (`vehicle_id`, `speed`, `latitude`, `longitude`) over HTTPS POST to **Amazon API Gateway**.
2. **Perimeter Authentication & Rate Limiting:** API Gateway validates the `x-api-key` header and enforces burst/rate limits before forwarding the request to AWS Lambda.
3. **Rule Evaluation & Persistence:** **AWS Lambda** calculates a 7-day expiration timestamp (`expires_at`), writes the record to **Amazon DynamoDB** (`PutItem`), and evaluates the speed threshold (`> 40.0 km/h`).
4. **Alerting & Resilience:** If a speed violation occurs, Lambda publishes an alert to **Amazon SNS**, which delivers an email notification to the Park Admin. Any unhandled processing errors route automatically to an **Amazon SQS Dead-Letter Queue (DLQ)**.

---

## 3. Key Architecture Decision Records (ADRs)

| Decision Area | Selected AWS Service | Rationale & Trade-offs |
| :--- | :--- | :--- |
| **Compute Layer** | **AWS Lambda** | Safari parks experience burst traffic during peak tour hours and zero traffic at night. Serverless compute scales automatically and incurs zero idle cost compared to EC2/ECS. |
| **Database Layer** | **Amazon DynamoDB** | On-demand capacity (`PAY_PER_REQUEST`) handles unpredictable write spikes seamlessly. Built-in **TTL** natively enforces the 7-day data retention policy without custom cron jobs. |
| **Encryption** | **AWS KMS (CMK)** | Customer Managed Keys with automatic annual rotation provide full auditability and control over cryptographic keys compared to default AWS-owned keys. |
| **CI/CD Authentication** | **GitHub OIDC** | Eliminates long-lived static AWS IAM credentials in GitHub Secrets by exchanging short-lived JWT tokens via AWS STS. |

---

## 4. Future Enhancements (Phase 2: Observability & Security Monitoring)

To elevate this architecture for full enterprise production readiness, the following observability and security monitoring controls are planned for Phase 2:

### 1. Security & Operational Alerting (CloudWatch Alarms)
* **Dead-Letter Queue (DLQ) Depth Alarm:** Trigger an immediate operational alert whenever `ApproximateNumberOfMessagesVisible > 0` on `safari-safety-tracker-dlq`, ensuring zero silent telemetry drops.
* **API Gateway Abuse Detection (`4XX` Spike Alarm):** Monitor spikes in `403 Forbidden` responses to detect unauthorized spoofing or brute-force API key attempts in real time.
* **Alert Channel Separation:** Route infrastructure and security alarms to a dedicated **Cloud/Security Ops SNS Topic**, keeping operational alerts separate from Park Admin business alerts.

### 2. Privacy-Preserving & Encrypted Logging
* **PII Sanitization:** Enforce structured JSON logging in Lambda that records only `vehicle_id`, `status`, and `timestamp`—explicitly excluding raw GPS coordinates from CloudWatch Logs so the 7-day DynamoDB TTL privacy boundary is not bypassed.
* **KMS-Encrypted Log Groups & Retention:** Encrypt CloudWatch Log Groups using the Customer Managed KMS Key (`tracker_kms`) and apply a **14-day retention policy** (`retention_in_days = 14`) to control storage costs and enforce data minimization.
* **Granular Log IAM:** Pre-provision Log Groups via Terraform and restrict the Lambda execution role strictly to `logs:CreateLogStream` and `logs:PutLogEvents` on the specific Log Group ARN.

### 3. FinOps Log Optimization
* **Error-Only / Sampled Access Logging:** Configure API Gateway access logs to capture `4XX`/`5XX` errors and anomalous traffic rather than verbose `200 OK` payloads, reducing CloudWatch ingestion costs (`$0.50/GB`) at scale.
