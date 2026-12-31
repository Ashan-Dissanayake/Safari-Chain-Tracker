import json
import logging
import os
import time
from decimal import Decimal, InvalidOperation
import boto3
from botocore.exceptions import ClientError

logger = logging.getLogger()
logger.setLevel(logging.INFO)

dynamodb = boto3.resource("dynamodb")
sns = boto3.client("sns")
sqs = boto3.client("sqs")

TABLE_NAME = os.environ["TABLE_NAME"]
COOLDOWN_TABLE_NAME = os.environ["COOLDOWN_TABLE_NAME"]
TOPIC_ARN = os.environ["TOPIC_ARN"]
DLQ_URL = os.environ.get("DLQ_URL", "")
SPEED_LIMIT_KMH = float(os.environ.get("SPEED_LIMIT_KMH", "40.0"))
ALERT_COOLDOWN_SECONDS = int(os.environ.get("ALERT_COOLDOWN_SECONDS", "300"))
TELEMETRY_TTL_SECONDS = 604800  # 7 days

telemetry_table = dynamodb.Table(TABLE_NAME)
cooldown_table = dynamodb.Table(COOLDOWN_TABLE_NAME)


def _response(status_code: int, payload: dict) -> dict:
    return {
        "statusCode": status_code,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(payload),
    }


def _parse_and_validate(event: dict) -> dict:
    if "body" in event and isinstance(event["body"], str):
        body = json.loads(event["body"])
    elif isinstance(event.get("body"), dict):
        body = event["body"]
    else:
        body = event

    if not isinstance(body, dict):
        raise ValueError("Request body must be a JSON object.")

    required_fields = ("vehicle_id", "speed", "latitude", "longitude")
    missing = [f for f in required_fields if f not in body]
    if missing:
        raise ValueError(f"Missing required fields: {', '.join(missing)}")

    vehicle_id = str(body["vehicle_id"]).strip()
    if not vehicle_id or len(vehicle_id) > 64:
        raise ValueError("vehicle_id must be a non-empty string (max 64 chars).")

    try:
        speed = float(body["speed"])
        lat = Decimal(str(body["latitude"]))
        lon = Decimal(str(body["longitude"]))
    except (TypeError, ValueError, InvalidOperation) as exc:
        raise ValueError("speed, latitude, and longitude must be valid numbers.") from exc

    if not (0.0 <= speed <= 200.0):
        raise ValueError("speed must be between 0 and 200 km/h.")
    if not (Decimal("-90") <= lat <= Decimal("90")):
        raise ValueError("latitude must be between -90 and 90.")
    if not (Decimal("-180") <= lon <= Decimal("180")):
        raise ValueError("longitude must be between -180 and 180.")

    return {
        "vehicle_id": vehicle_id,
        "speed": speed,
        "latitude": lat,
        "longitude": lon,
    }


def _acquire_alert_cooldown(vehicle_id: str, now_sec: int) -> bool:
    """Atomically acquire a 5-minute alert slot; returns False if in cooldown."""
    try:
        cooldown_table.put_item(
            Item={
                "vehicle_id": vehicle_id,
                "last_alert_at": now_sec,
                "expires_at": now_sec + ALERT_COOLDOWN_SECONDS,
            },
            ConditionExpression="attribute_not_exists(vehicle_id) OR expires_at < :now",
            ExpressionAttributeValues={":now": now_sec},
        )
        return True
    except ClientError as exc:
        if exc.response["Error"]["Code"] == "ConditionalCheckFailedException":
            return False
        raise


def lambda_handler(event, context):
    request_id = getattr(context, "aws_request_id", "local")

    try:
        data = _parse_and_validate(event)
    except (json.JSONDecodeError, ValueError) as exc:
        logger.warning(
            json.dumps(
                {
                    "event": "validation_failed",
                    "request_id": request_id,
                    "error": str(exc),
                }
            )
        )
        return _response(400, {"error": str(exc)})

    now_sec = int(time.time())
    timestamp_ms = int(time.time() * 1000)
    expires_at = now_sec + TELEMETRY_TTL_SECONDS

    try:
        telemetry_table.put_item(
            Item={
                "vehicle_id": data["vehicle_id"],
                "timestamp": timestamp_ms,
                "speed": Decimal(str(data["speed"])),
                "latitude": data["latitude"],
                "longitude": data["longitude"],
                "expires_at": expires_at,
            }
        )

        alert_sent = False
        cooldown_suppressed = False

        if data["speed"] > SPEED_LIMIT_KMH:
            if _acquire_alert_cooldown(data["vehicle_id"], now_sec):
                alert_msg = (
                    f"SAFETY ALERT: Safari Jeep '{data['vehicle_id']}' exceeded speed limit!\n"
                    f"Recorded Speed: {data['speed']} km/h (Limit: {SPEED_LIMIT_KMH} km/h)\n"
                    f"Location: {data['latitude']}, {data['longitude']}"
                )
                sns.publish(
                    TopicArn=TOPIC_ARN,
                    Subject=f"Speed Violation Alert - {data['vehicle_id']}",
                    Message=alert_msg,
                )
                alert_sent = True
            else:
                cooldown_suppressed = True

        # Privacy-preserving log: raw GPS coordinates intentionally omitted
        logger.info(
            json.dumps(
                {
                    "event": "telemetry_processed",
                    "request_id": request_id,
                    "vehicle_id": data["vehicle_id"],
                    "speed_violation": data["speed"] > SPEED_LIMIT_KMH,
                    "alert_sent": alert_sent,
                    "cooldown_suppressed": cooldown_suppressed,
                }
            )
        )

        return _response(
            200,
            {
                "message": "Telemetry processed securely",
                "alert_sent": alert_sent,
                "cooldown_suppressed": cooldown_suppressed,
            },
        )

    except Exception as exc:
     logger.error(
         json.dumps(
             {
                 "event": "processing_error",
                 "request_id": request_id,
                 "vehicle_id": data["vehicle_id"],
                 "error": str(exc),
             }
         )
     )
     if DLQ_URL:
         try:
             sqs.send_message(
                 QueueUrl=DLQ_URL,
                 MessageBody=json.dumps(
                     {
                         "request_id": request_id,
                         "vehicle_id": data["vehicle_id"],
                         "error": str(exc),
                     }
                 ),
             )
         except Exception as dlq_exc:
             logger.error(f"Failed to send failure record to DLQ: {dlq_exc}")
     return _response(500, {"error": "Internal processing error"})

