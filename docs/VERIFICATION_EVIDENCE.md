# Infrastructure & DevSecOps Verification Evidence

This document organizes live verification screenshots proving that all security, infrastructure, observability, and CI/CD controls for **Safari-Chain-Tracker** are deployed and functioning as designed.

> **How to Add Your Screenshots:**
> 1. Save your captured screenshot PNG/JPG files inside `docs/screenshots/` using the filenames below (or update the paths to match your filenames).
> 2. Ensure sensitive values (AWS Account IDs, personal emails, API keys) remain masked before committing.
> 3. Commit your screenshots together with this file when ready.

---

## 1. CI/CD DevSecOps Pipeline Gates (GitHub Actions)

Evidence from `.github/workflows/devsecops-ci.yml` showing enforced shift-left security gates (`terraform fmt/validate`, Checkov `soft_fail: false`, Gitleaks, `pytest`, blocking `pip-audit`, OIDC Read-Only PR Plan, and `main` OIDC CD Deployment).

* **Checkov IaC Security Scan (`113 passed, 0 failed`) & PR Plan OIDC Preview:**
  ![Checkov and PR Plan Passing](screenshots/01-ci-checkov-pr-plan.png)

* **Secrets, Dependency Audit (`pip-audit`), Unit Tests (`pytest`), & OIDC Prod Deploy:**
  ![Secrets Audit Tests and CD Deploy](screenshots/02-ci-audit-tests-deploy.png)

---

## 2. Live AWS Infrastructure Evidence Script (`scripts/collect-aws-evidence.ps1`)

Generated via read-only PowerShell verification (`.\scripts\collect-aws-evidence.ps1 -Environment prod`), with 12-digit AWS Account IDs and email endpoints automatically masked:

* **Bootstrap State, GitHub OIDC Roles, & KMS CMK Rotation (`[1/7]` – `[3/7]`):**
  ![Bootstrap OIDC and KMS Evidence](screenshots/03-ps-evidence-bootstrap-oidc-kms.png)

* **Edge Protection (API Gateway + WAFv2), Lambda, DynamoDB, SQS/SNS (`[4/7]` – `[6/7]`):**
  ![API GW WAFv2 Lambda DynamoDB Evidence](screenshots/04-ps-evidence-edge-compute-storage.png)

* **CloudWatch Observability & Final Verification Scorecard (`[7/7]` + Summary):**
  ![CloudWatch and Scorecard Evidence](screenshots/05-ps-evidence-observability-scorecard.png)

---

## 3. End-to-End Runtime Telemetry & Alerting Verification

Proof of edge validation (`400`/`403` rejections), speed violation alert delivery (`> 40 km/h`), DynamoDB persistence (`7-day TTL`), cooldown suppression, and CloudWatch observability:

* **Python Edge Simulator (`simulate_jeep.py`) Execution & API Responses:**
  ![Simulator Execution Output](screenshots/06-simulator-runtime-test.png)

* **Amazon SNS Email Alert Received (Speed Violation > 40 km/h):**
  ![SNS Email Alert](screenshots/07-sns-speed-alert-email.png)

* **CloudWatch Observability Dashboard & Alarms (`safari-safety-tracker-prod-observability`):**
  ![CloudWatch Dashboard and Alarms](screenshots/08-cloudwatch-dashboard-alarms.png)
