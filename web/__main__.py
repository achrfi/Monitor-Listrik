import argparse
import asyncio

from waitress import serve

from .app import LIVE_VIEWERS, create_app
from .https import serve_dashboard
from .monitor import WriterBusy

parser = argparse.ArgumentParser(description="Server lokal Monitor Listrik")
parser.add_argument("--host", default="127.0.0.1")
parser.add_argument("--port", type=int, default=8080)
parser.add_argument("--operator-file")
parser.add_argument("--https-port", type=int)
parser.add_argument("--cert")
parser.add_argument("--key")
args = parser.parse_args()
tls = (args.https_port, args.cert, args.key)
if any(tls) and not all(tls):
    parser.error("HTTPS memerlukan --https-port, --cert dan --key.")
app = create_app(operator_file=args.operator_file)
bridge = app.extensions["mqtt"]
try:
    bridge.start()
    try:
        if args.https_port:
            asyncio.run(serve_dashboard(app, args.host, args.port, *tls, LIVE_VIEWERS + 4))
        else:
            serve(app, host=args.host, port=args.port, threads=LIVE_VIEWERS + 4,
                  max_request_body_size=1024)
    except KeyboardInterrupt:
        pass
    finally:
        bridge.stop()
except WriterBusy as exc:
    raise SystemExit(str(exc)) from None
finally:
    bridge.monitor.history.close()
