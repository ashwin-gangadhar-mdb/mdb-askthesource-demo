"""Load Atlas URI from Secrets Manager in AWS, then start upstream SearchaaS."""

import json
import os
import sys


def load_atlas_uri() -> None:
    secret_arn = os.environ.get("ATLAS_URI_SECRET_ARN", "").strip()
    if not secret_arn:
        if not os.environ.get("ATLAS_URI"):
            raise RuntimeError("Set ATLAS_URI locally or ATLAS_URI_SECRET_ARN in AWS.")
        return

    import boto3

    region = os.environ.get("AWS_REGION") or os.environ.get("AWS_DEFAULT_REGION")
    secret = boto3.client("secretsmanager", region_name=region).get_secret_value(SecretId=secret_arn)
    value = secret.get("SecretString")
    if value is None:
        raise RuntimeError("Atlas URI secret must use SecretString, not binary data.")
    try:
        value = json.loads(value).get(os.environ.get("ATLAS_URI_SECRET_JSON_KEY", "uri"), "")
    except json.JSONDecodeError:
        pass
    if not isinstance(value, str) or not value.startswith(("mongodb://", "mongodb+srv://")):
        raise RuntimeError("Atlas URI secret is empty or has an invalid URI format.")
    os.environ["ATLAS_URI"] = value


if __name__ == "__main__":
    load_atlas_uri()
    if os.environ.get("SEARCHAAS_SERVICE", "mcp") == "api":
        command = [sys.executable, "-m", "uvicorn", "searchaas.api.app:app", "--host", "0.0.0.0", "--port", "8000"]
    else:
        command = [sys.executable, "-m", "searchaas.mcp_server.server"]
    os.execv(sys.executable, command)
