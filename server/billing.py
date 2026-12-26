"""Terminal-wide estimates. No meter credentials and no MQTT commands."""

import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from threading import Lock

from .protocol import ApiError, integer

WIB = timezone(timedelta(hours=7))


def wh(kwh):
    return None if kwh is None else round(kwh * 1000)


def nearest(numerator, denominator):
    # Round once, half up, including for fractional tariffs.
    return (2 * numerator + denominator) // (2 * denominator)


def estimate(config, purchase, sample, reset_id):
    """Use the current tariff for all estimates, even after a price change."""
    prepaid = config["mode"] == "prepaid"
    token = purchase if prepaid else None
    rate = config["rate_cents"] if not prepaid else None
    price, quantity = (token["amount"], token["wh"]) if token else (rate, 100_000)

    def cost(energy):
        return None if price is None or energy is None else nearest(energy * price, quantity)

    total = wh(sample["e"]) if sample and sample["alarm"] != 1 else None
    day = month = projected = used = period = None
    reset = bool(token and token["sample_id"] < reset_id)
    if total is not None:
        if token and not reset and total >= token["baseline_wh"]:
            used = total - token["baseline_wh"]
        if sample["hari"]:
            period = datetime.fromisoformat(sample["at"]).astimezone(WIB).strftime("%Y-%m")
            day, month = wh(sample["kwh_hari"]), wh(sample["kwh_bulan"])
            elapsed = sample["hari"] - 1
            if elapsed >= 3 and day is not None and month is not None and month >= day:
                # Average completed calendar days only. Today's consumption can
                # already exceed that average; never project less than observed.
                completed_wh = month - day
                remaining = sample["hari_bulan"] - sample["hari"]
                # Keep the daily average as a fraction until the final Wh.
                projected = month + nearest(
                    remaining * completed_wh + max(0, completed_wh - day * elapsed), elapsed
                )

    spent, forecast = cost(month), cost(projected)
    budget = config["budget"]
    alert = None
    if budget and spent is not None:
        if spent >= budget:
            alert = "limit"
        elif spent * 10 >= budget * 9:
            alert = "near"
        elif forecast is not None and forecast > budget:
            alert = "forecast"
    return {
        **config, "period": period,
        "effective_cents": nearest(price * 100_000, quantity) if price else None,
        "today": cost(day), "month": spent, "forecast": forecast, "forecast_wh": projected,
        "last_purchase_id": purchase["id"] if purchase else None,
        "purchase": token, "reset": reset, "used_wh": used, "used_cost": cost(used),
        "percent": nearest(used * 1000, quantity) / 10 if used is not None else None,
        "alert": alert,
    }


class Billing:
    def __init__(self, history):
        self.path, self.source = history.path, history.source
        self.lock = Lock()
        with closing(sqlite3.connect(self.path)) as db:
            db.executescript("""
                CREATE TABLE IF NOT EXISTS billing (
                    source TEXT PRIMARY KEY, revision INTEGER NOT NULL, mode TEXT NOT NULL,
                    rate_cents INTEGER, budget INTEGER
                );
                CREATE TABLE IF NOT EXISTS purchases (
                    id INTEGER PRIMARY KEY, source TEXT NOT NULL, recorded TEXT NOT NULL,
                    amount INTEGER NOT NULL, wh INTEGER NOT NULL,
                    baseline_wh INTEGER NOT NULL, sample_id INTEGER NOT NULL
                );
                CREATE INDEX IF NOT EXISTS purchases_source ON purchases(source, id);
            """)
            db.row_factory = sqlite3.Row
            row = db.execute(
                "SELECT revision,mode,rate_cents,budget FROM billing WHERE source=?", (self.source,)
            ).fetchone()
            self.config = dict(row) if row else {
                "revision": 0, "mode": "postpaid", "rate_cents": None, "budget": None,
            }
            latest = db.execute(
                "SELECT id,recorded,amount,wh,baseline_wh,sample_id FROM purchases "
                "WHERE source=? ORDER BY id DESC LIMIT 1", (self.source,)
            ).fetchone()
            self.latest = dict(latest) if latest else None

    def purchases(self):
        with closing(sqlite3.connect(self.path)) as db:
            db.row_factory = sqlite3.Row
            rows = db.execute(
                "SELECT id,recorded,amount,wh FROM purchases WHERE source=? ORDER BY id DESC",
                (self.source,),
            )
            return [dict(row) for row in rows]

    def save(self, monitor, body, *, topup=False):
        if not isinstance(body, dict) or not integer(body.get("revision"), 0, 2**53 - 1):
            raise ApiError("Versi pengaturan tidak valid.")
        with self.lock:
            if body["revision"] != self.config["revision"]:
                raise ApiError("Data listrik berubah. Tutup lalu buka lagi formulir.", 409)
            config = {**self.config, "revision": body["revision"] + 1}
            purchase = None
            if topup:
                if not (
                    body.keys() == {"revision", "amount", "wh"}
                    and integer(body["amount"], 1, 100_000_000)
                    and integer(body["wh"], 1, 100_000_000)
                ):
                    raise ApiError("Periksa nominal dan kWh yang diterima.")
                state = monitor.snapshot()
                sample = state["telemetri"]
                if config["mode"] != "prepaid":
                    raise ApiError("Pilih Prabayar terlebih dahulu.", 409)
                if not state["ready"] or sample["e"] is None or sample["alarm"] == 1:
                    raise ApiError("Tunggu pembacaan energi PZEM yang valid dan terkini.", 409)
                purchase = {
                    "recorded": datetime.now(WIB).isoformat(), "amount": body["amount"],
                    "wh": body["wh"], "baseline_wh": wh(sample["e"]), "sample_id": sample["id"],
                }
            else:
                if not (
                    body.keys() == {"revision", "mode", "budget", "rate_cents"}
                    and body["mode"] in ("prepaid", "postpaid")
                    and (body["budget"] is None or integer(body["budget"], 1, 1_000_000_000))
                    and (integer(body["rate_cents"], 1, 10_000_000)
                         or (body["mode"] == "prepaid" and body["rate_cents"] is None))
                ):
                    raise ApiError("Periksa mode, tarif per kWh dan anggaran bulanan.")
                config.update(mode=body["mode"], budget=body["budget"], rate_cents=body["rate_cents"])

            # Never hold the live MQTT/SSE condition while waiting for SQLite.
            try:
                with closing(sqlite3.connect(self.path, timeout=2)) as db, db:
                    db.execute(
                        "INSERT OR REPLACE INTO billing(source,revision,mode,rate_cents,budget) "
                        "VALUES (?,?,?,?,?)",
                        (self.source, config["revision"], config["mode"],
                         config["rate_cents"], config["budget"]),
                    )
                    if purchase:
                        purchase["id"] = db.execute(
                            "INSERT INTO purchases(source,recorded,amount,wh,baseline_wh,sample_id) "
                            "VALUES (:source,:recorded,:amount,:wh,:baseline_wh,:sample_id)",
                            {"source": self.source, **purchase},
                        ).lastrowid
            except sqlite3.Error as exc:
                raise ApiError("Data listrik gagal disimpan. Coba lagi.", 503) from exc

            with monitor.changed:
                self.config = config
                if purchase:
                    self.latest = purchase
                monitor._notify()
            return config
