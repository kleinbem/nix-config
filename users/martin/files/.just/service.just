# `os service::*` — generic systemd service control.

[positional-arguments]
start name:
    sudo systemctl start -- "$1"

[positional-arguments]
stop name:
    sudo systemctl stop -- "$1"

[positional-arguments]
restart name:
    sudo systemctl restart -- "$1"

[positional-arguments]
status name:
    systemctl status -- "$1"
