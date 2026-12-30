"""Run the AliSpi FastAPI + WebSocket backend server."""

import os
import signal
import threading
import time

import uvicorn
from alispi.config import config


def _stop_with_app(app_pid: int) -> None:
    """If the app crashes or is force-quit, stop too: a leftover backend would keep the port from the next version."""
    while os.getppid() == app_pid:
        time.sleep(1)
    os.kill(os.getpid(), signal.SIGTERM)
    time.sleep(10)  # time to end downloads and close browsers
    os._exit(0)


if __name__ == "__main__":
    if app_pid := os.getenv("ALISPI_PARENT_PID"):
        threading.Thread(target=_stop_with_app, args=(int(app_pid),), daemon=True).start()
    uvicorn.run(
        "alispi.server:app",
        host=config.host,
        port=config.port,
        reload=False,
        log_level="info",
    )
