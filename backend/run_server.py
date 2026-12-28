"""Run the Arachnid FastAPI + WebSocket backend server."""

import uvicorn
from arachnid.config import config

if __name__ == "__main__":
    uvicorn.run(
        "arachnid.server:app",
        host=config.host,
        port=config.port,
        reload=False,
        log_level="info",
    )
