import logging
import secrets

import paho.mqtt.client as mqtt

from .monitor import ApiError
from .protocol import CONTROL_LIMITS, TOPICS

logger = logging.getLogger(__name__)


class MqttBridge:
    def __init__(self, config, monitor):
        self.config = config
        self.monitor = monitor
        self.topics = {f"{config.prefix}/{name}": name for name in TOPICS}
        client_id = "flask-" + secrets.token_hex(8)
        if client_id == config.device_id:
            client_id += "b"
        self.client = client = mqtt.Client(
            mqtt.CallbackAPIVersion.VERSION2, client_id=client_id, clean_session=True
        )
        if config.username:
            client.username_pw_set(config.username, config.password)
        if config.tls:
            client.tls_set(ca_certs=config.ca_file)
        client.reconnect_delay_set(min_delay=1, max_delay=30)
        client.on_connect = self._connected
        client.on_disconnect = self._disconnected
        client.on_message = self._message
        client.on_publish = self._published
        client.on_subscribe = self._subscribed

    def start(self):
        self.monitor.history.claim_writer()
        self.client.connect_async(self.config.host, self.config.port, keepalive=15)
        self.client.loop_start()

    def stop(self):
        self.client.disconnect()
        self.client.loop_stop()

    def _connected(self, client, userdata, flags, reason, properties):
        if reason.is_failure:
            logger.warning("Broker menolak koneksi: %s", reason)
            self.monitor.connection(False)
            return
        rc, _ = client.subscribe([(topic, 0) for topic in self.topics])
        self.monitor.connection(rc == mqtt.MQTT_ERR_SUCCESS)

    def _subscribed(self, client, userdata, mid, reasons, properties):
        if any(code.is_failure for code in reasons):
            logger.error("Broker menolak langganan. Periksa izin keempat topik.")
            self.monitor.connection(False)

    def _disconnected(self, client, userdata, flags, reason, properties):
        self.monitor.connection(False)

    def _message(self, client, userdata, message):
        try:
            suffix = self.topics.get(message.topic)
            if suffix:
                self.monitor.ingest(suffix, message.payload, message.retain)
        except UnicodeError:
            logger.exception("Pesan MQTT tidak dapat diproses.")

    def _published(self, client, userdata, mid, reason, properties):
        self.monitor.published(mid)

    def publish(self, target, payload):
        if target not in CONTROL_LIMITS and target != "wifi":
            raise ApiError("Target tidak didukung.")
        return self._send(f"set/{target}", payload)

    def provision(self, session, ssid, password):
        cfg = self.config
        if not (cfg.tls and cfg.ca_file and cfg.username and cfg.password):
            raise ApiError("Penambahan jaringan memerlukan MQTT privat dengan TLS dan akun.", 503)
        name = ssid.encode("utf-8")
        packet = session.to_bytes(4, "big") + bytes((len(name), len(password)))
        return self._send("provision/wifi", packet + name + password.encode("ascii"))

    def _send(self, suffix, payload):
        if not self.client.is_connected():
            raise ApiError("Koneksi broker terputus.", 503)
        # Clean session + QoS 0: no replay of commands on reconnect.
        info = self.client.publish(
            f"{self.config.prefix}/{suffix}", payload, qos=0, retain=False
        )
        if info.rc != mqtt.MQTT_ERR_SUCCESS:
            raise ApiError("Gagal mengirim perintah ke broker.", 503)
        return info.mid
