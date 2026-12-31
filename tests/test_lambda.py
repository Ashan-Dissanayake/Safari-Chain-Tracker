import importlib
import json
import os
import sys
from pathlib import Path
from unittest.mock import patch

import boto3
import pytest
from moto import mock_aws

SRC_DIR = str(Path(__file__).resolve().parents[1] / "src")
if SRC_DIR not in sys.path:
    sys.path.insert(0, SRC_DIR)


@pytest.fixture
def aws_env():
    with mock_aws():
        os.environ["AWS_DEFAULT_REGION"] = "ap-south-1"
        os.environ["AWS_ACCESS_KEY_ID"] = "testing"
        os.environ["AWS_SECRET_ACCESS_KEY"] = "testing"
        os.environ["TABLE_NAME"] = "test-telemetry"
        os.environ["COOLDOWN_TABLE_NAME"] = "test-cooldown"
        os.environ["SPEED_LIMIT_KMH"] = "40.0"
        os.environ["ALERT_COOLDOWN_SECONDS"] = "300"

        ddb = boto3.resource("dynamodb", region_name="ap-south-1")
        ddb.create_table(
            TableName="test-telemetry",
            KeySchema=[
                {"AttributeName": "vehicle_id", "KeyType": "HASH"},
                {"AttributeName": "timestamp", "KeyType": "RANGE"},
            ],
            AttributeDefinitions=[
                {"AttributeName": "vehicle_id", "AttributeType": "S"},
                {"AttributeName": "timestamp", "AttributeType": "N"},
            ],
            BillingMode="PAY_PER_REQUEST",
        )
        ddb.create_table(
            TableName="test-cooldown",
            KeySchema=[{"AttributeName": "vehicle_id", "KeyType": "HASH"}],
            AttributeDefinitions=[{"AttributeName": "vehicle_id", "AttributeType": "S"}],
            BillingMode="PAY_PER_REQUEST",
        )

        sns = boto3.client("sns", region_name="ap-south-1")
        topic_arn = sns.create_topic(Name="test-alerts")["TopicArn"]
        os.environ["TOPIC_ARN"] = topic_arn

        sqs = boto3.client("sqs", region_name="ap-south-1")
        dlq_url = sqs.create_queue(QueueName="test-dlq")["QueueUrl"]
        os.environ["DLQ_URL"] = dlq_url

        if "lambda_function" in sys.modules:
            lf = importlib.reload(sys.modules["lambda_function"])
        else:
            lf = importlib.import_module("lambda_function")

        yield lf, ddb, sqs, dlq_url


def test_valid_normal_speed_writes_dynamodb_no_alert(aws_env):
    lf, ddb, _, _ = aws_env
    event = {
        "body": json.dumps(
            {
                "vehicle_id": "JEEP-01",
                "speed": 30.5,
                "latitude": 8.015,
                "longitude": 80.825,
            }
        )
    }
    res = lf.lambda_handler(event, None)
    body = json.loads(res["body"])

    assert res["statusCode"] == 200
    assert body["alert_sent"] is False
    items = ddb.Table("test-telemetry").scan()["Items"]
    assert len(items) == 1
    assert items[0]["vehicle_id"] == "JEEP-01"


def test_speed_violation_triggers_alert_once_within_cooldown(aws_env):
    lf, _, _, _ = aws_env
    payload = {
        "body": json.dumps(
            {
                "vehicle_id": "JEEP-02",
                "speed": 55.0,
                "latitude": 8.015,
                "longitude": 80.825,
            }
        )
    }

    first = lf.lambda_handler(payload, None)
    second = lf.lambda_handler(payload, None)

    assert json.loads(first["body"])["alert_sent"] is True
    second_body = json.loads(second["body"])
    assert second_body["alert_sent"] is False
    assert second_body["cooldown_suppressed"] is True


def test_invalid_payload_returns_400(aws_env):
    lf, _, _, _ = aws_env
    res = lf.lambda_handler({"body": json.dumps({"vehicle_id": "JEEP-03", "speed": -5, "latitude": 0, "longitude": 0})}, None)
    assert res["statusCode"] == 400


def test_downstream_failure_forwards_to_dlq(aws_env):
    lf, _, sqs, dlq_url = aws_env
    event = {
        "body": json.dumps(
            {
                "vehicle_id": "JEEP-ERR",
                "speed": 25.0,
                "latitude": 8.0,
                "longitude": 80.8,
            }
        )
    }
    with patch.object(lf.telemetry_table, "put_item", side_effect=RuntimeError("DDB outage")):
        res = lf.lambda_handler(event, None)

    assert res["statusCode"] == 500
    msgs = sqs.receive_message(QueueUrl=dlq_url).get("Messages", [])
    assert len(msgs) == 1
    assert "DDB outage" in msgs[0]["Body"]
