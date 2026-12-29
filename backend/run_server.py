"""Run the AliSpi FastAPI + WebSocket backend server."""

import uvicorn
from alispi.config import config

if __name__ == "__main__":
    uvicorn.run(
        "alispi.server:app",
        host=config.host,
        port=config.port,
        reload=False,
        log_level="info",
    )
