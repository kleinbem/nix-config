# `os ai::*` — the local MeshLLM inference node and the Cadre dashboard.

# Start MeshLLM. It stays off at boot so its memory is free for builds.
up:
    sudo systemctl start mesh-llm.service

# Stop MeshLLM.
down:
    sudo systemctl stop mesh-llm.service

# Status snapshot of MeshLLM and the Cadre dashboard.
status:
    systemctl status mesh-llm.service cadre-web.service

# Follow logs from MeshLLM and the Cadre dashboard.
logs:
    journalctl -u mesh-llm.service -u cadre-web.service -f
