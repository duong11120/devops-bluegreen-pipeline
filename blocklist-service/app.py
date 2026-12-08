from flask import Flask, request, Response, jsonify
from datetime import datetime, timezone
import psycopg2
import os
from functools import wraps

app = Flask(__name__)
API_KEY = os.environ.get("BLOCK_API_KEY")

# Database connection
def get_connection():
    return psycopg2.connect(
        host=os.environ.get("DB_HOST", "db"),
        dbname=os.environ.get("DB_NAME", "blocklist"),
        user=os.environ.get("DB_USER", "postgres"),
        password=os.environ.get("DB_PASSWORD", "postgres"),
    )

# Require API key decorator
def require_api_key(f):
    @wraps(f)
    def decorated(*args, **kwargs):
        provided_key = request.headers.get("X-API-KEY")

        if not API_KEY or provided_key != API_KEY:
            return {"error": "Unauthorized"}, 401

        return f(*args, **kwargs)

    return decorated

# /blocklist endpoint to add a record via POST request
@app.route("/blocklist", methods=["POST"])
@require_api_key
def add_record():
    body = request.get_data(as_text=True).strip()
    ip, path = body.split(",", 1)

    conn = get_connection()
    cur = conn.cursor()

    cur.execute("SELECT COUNT(*) FROM blocklist_records WHERE ip_address = %s", (ip,))
    count = cur.fetchone()[0]

    if count < 2:
        cur.execute(
            "INSERT INTO blocklist_records (ip_address, path) VALUES (%s, %s)",
            (ip, path),
        )
        conn.commit()
        count += 1

    cur.close()
    conn.close()

    result = "true" if count >= 2 else "false"
    return Response(result, mimetype="text/plain")

# /blocklist endpoint to list blocked IPs with at least 2 records
@app.route("/blocklist", methods=["GET"])
@require_api_key
def list_blocked():
    conn = get_connection()
    cur = conn.cursor()
    cur.execute("""
        SELECT ip_address, path, created_at FROM blocklist_records
        WHERE ip_address IN (
            SELECT ip_address FROM blocklist_records
            GROUP BY ip_address HAVING COUNT(*) >= 2
        )
        ORDER BY ip_address ASC
    """)
    rows = cur.fetchall()
    cur.close()
    conn.close()

    lines = [
        f"{ip},{path},{ts.strftime('%Y-%m-%dT%H:%M:%SZ')}"
        for ip, path, ts in rows
    ]
    return Response("\n".join(lines), mimetype="text/plain")

# /isBlocked endpoint to check if an IP is blocked
@app.route("/isBlocked", methods=["GET"])
@require_api_key
def is_blocked():
    ip = request.args.get("ip", "")

    conn = get_connection()
    cur = conn.cursor()

    cur.execute(
        """
        SELECT COUNT(*)
        FROM whitelist
        WHERE ip_address = %s
        """,
        (ip,)
    )

    whitelisted = cur.fetchone()[0]

    if whitelisted > 0:
        cur.close()
        conn.close()
        return Response("false", mimetype="text/plain")

    cur.execute(
        """
        SELECT COUNT(*)
        FROM blocked_ips
        WHERE ip_address = %s
        """,
        (ip,)
    )

    manually_blocked = cur.fetchone()[0]

    if manually_blocked > 0:
        cur.close()
        conn.close()
        return Response("true", mimetype="text/plain")

    cur.execute(
        """
        SELECT COUNT(*)
        FROM blocklist_records
        WHERE ip_address = %s
        """,
        (ip,)
    )

    count = cur.fetchone()[0]
    cur.close()
    conn.close()
    result = "true" if count >= 2 else "false"
    return Response(result, mimetype="text/plain")

# Health check endpoint
@app.route("/health")
def health():
    return {"status": "ok"}, 200

# /whitelist endpoint to get the list of whitelisted IPs
@app.route("/whitelist", methods=["GET"])
@require_api_key
def list_whitelist():
    
    conn = get_connection()
    cur = conn.cursor()

    cur.execute("""
        SELECT ip_address, created_at
        FROM whitelist
        ORDER BY ip_address ASC
    """)

    rows = cur.fetchall()

    cur.close()
    conn.close()

    result = [
        {
            "ip": ip,
            "created_at": ts.strftime("%Y-%m-%dT%H:%M:%SZ")
        }
        for ip, ts in rows
    ]

    return result, 200

# /whitelist endpoint to add an IP to the whitelist
@app.route("/whitelist", methods=["POST"])
@require_api_key
def add_whitelist():
    data = request.get_json()

    if not data or "ip" not in data:
        return {"error": "IP address is required"}, 400

    ip = data["ip"]

    conn = get_connection()
    cur = conn.cursor()

    try:
        cur.execute(
            """
            INSERT INTO whitelist (ip_address)
            VALUES (%s)
            ON CONFLICT (ip_address) DO NOTHING
            """,
            (ip,)
        )

        conn.commit()

    finally:
        cur.close()
        conn.close()

    return {
        "message": "IP added to whitelist",
        "ip": ip
    }, 201

# /block endpoint to add an IP to the blocked list manually
@app.route("/block", methods=["POST"])
@require_api_key
def add_blocked_ip():
    data = request.get_json()

    if not data or "ip" not in data:
        return {"error": "IP address is required"}, 400

    ip = data["ip"]

    conn = get_connection()
    cur = conn.cursor()

    try:
        cur.execute(
            """
            INSERT INTO blocked_ips (ip_address)
            VALUES (%s)
            ON CONFLICT (ip_address) DO NOTHING
            """,
            (ip,)
        )

        conn.commit()

    finally:
        cur.close()
        conn.close()

    return {
        "message": "IP added to blocklist",
        "ip": ip
    }, 201

# /blocked endpoint to list blocked IPs
@app.route("/blocked", methods=["GET"])
@require_api_key
def list_blocked_ips():
    conn = get_connection()
    cur = conn.cursor()

    cur.execute("""
        SELECT ip_address, created_at
        FROM blocked_ips
        ORDER BY ip_address ASC
    """)

    rows = cur.fetchall()

    cur.close()
    conn.close()

    result = [
        {
            "ip": ip,
            "created_at": ts.strftime("%Y-%m-%dT%H:%M:%SZ")
        }
        for ip, ts in rows
    ]

    return result, 200

# /reset endpoint to clear all blocklist records, blocked IPs, and whitelist entries
@app.route("/reset", methods=["POST"])
@require_api_key
def reset_blocklist():
    conn = get_connection()
    cur = conn.cursor()

    try:
        cur.execute("DELETE FROM blocklist_records")
        cur.execute("DELETE FROM blocked_ips")
        cur.execute("DELETE FROM whitelist")

        conn.commit()

    finally:
        cur.close()
        conn.close()

    return {
        "message": "Blocklist reset completed"
    }, 200


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=int(os.environ.get("PORT",5001)))