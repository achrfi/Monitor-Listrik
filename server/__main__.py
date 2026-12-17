import argparse

from waitress import serve

from .app import LIVE_VIEWERS, create_app

parser = argparse.ArgumentParser(description="Server lokal Monitor Listrik")
parser.add_argument("--host", default="127.0.0.1")
parser.add_argument("--port", type=int, default=8080)
args = parser.parse_args()
app = create_app()
bridge = app.extensions["mqtt"]
bridge.start()
try:
    serve(app, host=args.host, port=args.port, threads=LIVE_VIEWERS + 4)
finally:
    bridge.stop()
    bridge.monitor.history.close()
