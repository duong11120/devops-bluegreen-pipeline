from flask import Flask, request, Response
import requests
import os

app = Flask(__name__)

API_KEY = os.environ.get("BLOCK_API_KEY")

BLOCKLIST_HEADERS = {
    "X-API-KEY": API_KEY
}

LOG_SERVICE_URL = os.environ.get("LOG_SERVICE_URL", "http://log-service:5000")
BLOCKLIST_SERVICE_URL = os.environ.get("BLOCKLIST_SERVICE_URL", "http://blocklist-service:5001")

def get_client_ip():
    xff = request.headers.get("X-Forwarded-For")
    if xff:
        return xff.split(",")[0].strip()
    return request.remote_addr

@app.route("/", methods=["GET"])
def root():
    ip = get_client_ip()
    try:
        blocked_resp = requests.get(f"{BLOCKLIST_SERVICE_URL}/isBlocked", params={"ip": ip}, headers=BLOCKLIST_HEADERS, timeout=5)
        if blocked_resp.text.strip() == "true":
            return Response("", status=404)

        log_resp = requests.get(LOG_SERVICE_URL, timeout=5)
        return Response(log_resp.text, status=log_resp.status_code, mimetype="text/plain")
    except requests.RequestException:
        return Response("", status=502)

@app.route("/log", methods=["GET"])
def log():
    try:
        resp = requests.get(f"{LOG_SERVICE_URL}/log", timeout=5)
        return Response(resp.text, status=resp.status_code, mimetype="text/plain")
    except requests.RequestException:
        return Response("", status=502)


@app.route("/", defaults={"path": ""}, methods=["GET", "POST", "PUT", "DELETE", "PATCH"])
@app.route("/<path:path>", methods=["GET", "POST", "PUT", "DELETE", "PATCH"])
def catch_all(path):
    # Browsers and crawlers request these automatically; do not count them as suspicious
    if path in ("favicon.ico", "robots.txt") or path.startswith(".well-known/"):
        return Response("", status=404)

    ip = get_client_ip()
    body = f"{ip},/{path}"
    try:
        resp = requests.post(
            f"{BLOCKLIST_SERVICE_URL}/blocklist",
            data=body,
            headers=BLOCKLIST_HEADERS,
            timeout=5)
        if resp.text.strip() == "true":
            return Response("", status=404)
        else:
            return Response("", status=401)
    except requests.RequestException:
        return Response("", status=502)


@app.route("/health")
def health():
    return {"status": "ok"}, 200


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT", 3001)))