"""TLS listener for the dashboard. Both listeners share one Flask app and MQTT client."""

import asyncio
import ssl
from threading import Thread

from waitress.server import create_server


async def _copy(reader, writer):
    while chunk := await reader.read(65536):
        writer.write(chunk)
        await writer.drain()


async def serve_dashboard(app, host, port, https_port, cert, key, threads):
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(cert, key)
    # Only the TLS listener forwards to this private loopback port. No proxy
    # headers or HTTP parsing here; Waitress handles HTTP and streaming SSE.
    options = {"threads": threads, "max_request_body_size": 1024}
    secure = create_server(app, host="127.0.0.1", port=0, url_scheme="https", **options)
    public = create_server(app, host=host, port=port, **options)
    slots = asyncio.Semaphore(64)

    async def forward(reader, writer):
        upstream = None
        tasks = []
        try:
            if slots.locked():
                return
            async with slots:
                source, upstream = await asyncio.open_connection("127.0.0.1", secure.effective_port)
                tasks = [
                    asyncio.create_task(_copy(reader, upstream)),
                    asyncio.create_task(_copy(source, writer)),
                ]
                await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
        except OSError:
            pass  # Peer disconnected while opening the loopback connection.
        finally:
            for task in tasks:
                task.cancel()
            if upstream:
                upstream.close()
            writer.close()
            await asyncio.gather(*tasks, return_exceptions=True)

    try:
        server = await asyncio.start_server(
            forward, host, https_port, ssl=context, ssl_handshake_timeout=6
        )
        async with server:
            for listener in (secure, public):
                Thread(target=listener.run, daemon=True).start()
            await server.serve_forever()
    finally:
        for listener in (secure, public):
            listener.close()
            listener.task_dispatcher.shutdown()
