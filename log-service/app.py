from flask import Flask, Response
import os

app = Flask(__name__)

RELEASE_HISTORY_FILE = "release_history.md"


@app.route("/", methods=["GET"])
def release_history():

    if not os.path.exists(RELEASE_HISTORY_FILE):
        return Response(
            "Release history file not found",
            status=404,
            mimetype="text/plain"
        )

    with open(RELEASE_HISTORY_FILE, "r", encoding="utf-8") as f:
        content = f.read()

    return Response(content, mimetype="text/plain")


@app.route("/health")
def health():
    return {"status": "ok"}, 200


if __name__ == "__main__":
    app.run(
        host="0.0.0.0",
        port=int(os.environ.get("PORT", 5000))
    )