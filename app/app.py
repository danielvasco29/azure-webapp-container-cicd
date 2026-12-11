"""Aplicação mínima para demonstrar o pipeline: responde na raiz e expõe /health."""

import os
import socket
from datetime import datetime, timezone

from flask import Flask, jsonify

app = Flask(__name__)

STARTED_AT = datetime.now(timezone.utc).isoformat()


def _info():
    return {
        "app": "azure-webapp-container-cicd",
        "version": os.environ.get("APP_VERSION", "dev"),
        "environment": os.environ.get("APP_ENVIRONMENT", "local"),
        "host": socket.gethostname(),
        "started_at": STARTED_AT,
    }


@app.get("/")
def index():
    return jsonify(_info())


@app.get("/health")
def health():
    # Usado pelo health check do App Service e pelo smoke test do pipeline.
    return jsonify(status="ok", version=os.environ.get("APP_VERSION", "dev"))


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", "8000")))
