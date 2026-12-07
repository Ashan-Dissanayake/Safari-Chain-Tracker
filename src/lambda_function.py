import json
import os
import time
from decimal import Decimal
import boto3

dynamodb = boto3.resource("dynamodb")
sns = boto3.client("sns")

TABLE_NAME = os.environ["TABLE_NAME"]
TOPIC_ARN = os.environ["TOPIC_ARN"]
table = dynamodb.Table(TABLE_NAME)


def lambda_handler(event, context):
    try:
        # Support both direct Lambda test events and API Gateway proxy events
        if "body" in event and isinstance(event["body"], str):
            body = json.loads(event["body"])
        else:
            body = event

        vehicle_id = str(body["vehicle_id"])
        speed = float(body["speed"])
        lat = Decimal(str(body["latitude"]))
        lon = Decimal(str(body["longitude"]))

        current_time = int(time.time())
        expires_at = current_time + 604800  # 7-day TTL

        # 1. Write telemetry to DynamoDB
        table.put_item(
            Item={
                "vehicle_id": vehicle_id,
                "timestamp": current_time,
                "speed": Decimal(str(speed)),
                "latitude": lat,
                "longitude": lon,
                "expires_at": expires_at,
            }
        )

        # 2. Check Rule: Speed Limit > 40 km/h
        if speed > 40.0:
            alert_msg = (
                f"SAFETY ALERT: Safari Jeep '{vehicle_id}' exceeded speed limit!\n"
                f"Recorded Speed: {speed} km/h\n"
                f"Location: {lat}, {lon}"
            )
            sns.publish(
                TopicArn=TOPIC_ARN,
                Subject=f"Speed Violation Alert - {vehicle_id}",
                Message=alert_msg,
            )

        return {
            "statusCode": 200,
            "body": json.dumps({"message": "Telemetry processed securely"}),
        }

    except Exception as e:
        print(f"Error processing event: {str(e)}")
        raise e
