import hmac
import os
import time
from pathlib import Path
from threading import BoundedSemaphore

from flask import Flask, Response, jsonify, request, send_from_directory

from .monitor import History, Monitor
from .mqtt import MqttBridge
from .operator_token import read_token
from .protocol import ApiError, Broker

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "server" / "data"
LIVE_VIEWERS = 8


def create_app(
    database=None, operator_token=None, broker=None, clock=time.monotonic, *, operator_file=None
):
    token_path = Path(operator_file).absolute() if operator_file is not None else None
    fixed_token = None
    if token_path is not None:
        if not read_token(token_path):
            raise RuntimeError("Berkas token operator tidak tersedia atau tidak valid.")
    else:
        token = operator_token or os.getenv("IOT_OPERATOR_TOKEN")
        if not token:
            raise RuntimeError("Atur IOT_OPERATOR_TOKEN.")
        fixed_token = token.encode()

    def authorized(received):
        current = read_token(token_path) if token_path is not None else fixed_token
        return current is not None and hmac.compare_digest(b"Bearer " + current, received)

    config = broker or Broker.load(os.getenv("IOT_MQTT_CONFIG", DATA / "mqtt.json"))
    history = History(database or os.getenv("IOT_DB", DATA / "monitor.sqlite3"), config.source)
    monitor = Monitor(history, clock)
    bridge = MqttBridge(config, monitor)
    web_dir = ROOT / "app" / "build" / "web"
    app = Flask(__name__, static_folder=None)
    app.extensions.update(mqtt=bridge, monitor=monitor)
    app.config["MAX_CONTENT_LENGTH"] = 1024
    stream_slots = BoundedSemaphore(LIVE_VIEWERS)

    @app.before_request
    def authorize():
        if request.path.startswith("/api/"):
            received = request.headers.get("Authorization", "").encode()
            if not authorized(received):
                raise ApiError("Token akses tidak cocok.", 401)

    @app.errorhandler(ApiError)
    def api_error(error):
        return jsonify(error=str(error)), error.status

    @app.errorhandler(413)
    def body_too_large(_error):
        return jsonify(error="Ukuran data terlalu besar."), 413

    @app.after_request
    def cache_policy(response):
        if request.path.startswith("/api/") or request.path in (
            "/",
            "/index.html",
            "/flutter_bootstrap.js",
        ):
            response.headers["Cache-Control"] = "no-store"
        return response

    @app.get("/api/state")
    def state():
        return jsonify(monitor.snapshot())

    @app.get("/api/state/stream")
    def stream():
        if not stream_slots.acquire(blocking=False):
            raise ApiError("Terlalu banyak dashboard tersambung. Mencoba ulang.", 503)
        received = request.headers.get("Authorization", "").encode()

        def frames():
            # Revoke existing SSE clients on the next frame or heartbeat, even when idle.
            for frame in monitor.stream():
                if not authorized(received):
                    return
                yield frame

        response = Response(frames(), mimetype="text/event-stream")
        response.headers["X-Accel-Buffering"] = "no"
        response.call_on_close(stream_slots.release)
        return response

    @app.post("/api/commands")
    def command():
        return jsonify(monitor.command(request.get_json(silent=True), bridge.publish)), 202

    @app.post("/api/billing")
    def billing():
        return jsonify(monitor.billing.save(monitor, request.get_json(silent=True)))

    @app.get("/api/billing/purchases")
    def purchases():
        return jsonify(purchases=monitor.billing.purchases())

    @app.post("/api/billing/purchases")
    def topup():
        return jsonify(monitor.billing.save(monitor, request.get_json(silent=True), topup=True)), 201

    @app.post("/api/wifi")
    def wifi():
        return jsonify(monitor.switch_wifi(request.get_json(silent=True), bridge.publish)), 202

    @app.post("/api/wifi/networks")
    def add_wifi():
        # Never trust client-supplied Forwarded headers to establish TLS.
        local = request.remote_addr in ("127.0.0.1", "::1") and request.host.partition(":")[0] in (
            "localhost", "127.0.0.1"
        )
        if not (request.is_secure or local):
            raise ApiError("Gunakan HTTPS atau buka dashboard di localhost laptop.", 403)
        return jsonify(monitor.add_wifi(request.get_json(silent=True), bridge.provision)), 202

    @app.get("/api/history")
    def measurements():
        hours = request.args.get("hours", "1")
        if hours not in ("1", "6", "24"):
            raise ApiError("Pilih 1, 6, atau 24 jam.")
        return jsonify(history.read(int(hours), time.time()))

    @app.get("/")
    def dashboard():
        if not (web_dir / "index.html").is_file():
            return "Dashboard belum dibangun. Jalankan flutter build web dari folder app.", 503
        return send_from_directory(web_dir, "index.html")

    @app.get("/<path:filename>")
    def frontend_asset(filename):
        return send_from_directory(web_dir, filename)

    return app
