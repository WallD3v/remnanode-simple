
#!/usr/bin/env bash

set -euo pipefail

URL="https://github.com/WallD3v/remnanode-simple/raw/refs/heads/main/files/relay-final"
SERVICE_DIR="$HOME/.config/systemd/user"
SERVICE_FILE="$SERVICE_DIR/relay.service"

valid_port() {
    [[ "$1" =~ ^[0-9]{1,5}$ ]] &&
        (( 10#$1 >= 1 && 10#$1 <= 65535 ))
}

port_available() {
    local sockets
    sockets=$(ss -H -tan "sport = :$1") || return 1
    [[ -z "$sockets" ]] || return 1
    sockets=$(ss -H -uan "sport = :$1") || return 1
    [[ -z "$sockets" ]]
}

valid_ip() {
    local a b c d

    [[ "$1" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || return 1

    IFS=. read -r a b c d <<< "$1"

    for octet in "$a" "$b" "$c" "$d"; do
        (( 10#$octet <= 255 )) || return 1
    done
}

mapfile -t ips < <(
    ip -o -4 addr show |
        awk '{print $4}' |
        cut -d/ -f1 |
        sort -u
)

((${#ips[@]} > 0)) || exit 1

PS3="Select relay IP: "

select relay_ip in "${ips[@]}"; do
    [[ -n "$relay_ip" ]] && break
done

while true; do
    read -rp "Enter relay port: " relay_port

    valid_port "$relay_port" || continue
    relay_port=$((10#$relay_port))

    (( relay_port < 65535 )) || continue
    port_available "$relay_port" || continue

    stop_ports=()

    for ((offset = 1; offset <= 1000; offset++)); do
        candidate=$((relay_port + offset))

        (( candidate <= 65535 )) || break
        stop_ports+=("$candidate")
    done

    relay_stop_port=""

    while ((${#stop_ports[@]} > 0)); do
        index=$((RANDOM % ${#stop_ports[@]}))
        candidate="${stop_ports[$index]}"

        if port_available "$candidate"; then
            relay_stop_port="$candidate"
            break
        fi

        unset 'stop_ports[index]'
        stop_ports=("${stop_ports[@]}")
    done

    [[ -n "$relay_stop_port" ]] && break
done

while true; do
    read -rp "Enter forward IP: " forward_ip
    valid_ip "$forward_ip" && break
done

while true; do
    read -rp "Enter forward port: " forward_port

    if valid_port "$forward_port"; then
        forward_port=$((10#$forward_port))
        break
    fi
done

tmp_file=$(mktemp "$HOME/.relay.XXXXXX")
trap 'rm -f "$tmp_file"' EXIT

curl -fsSL "$URL" -o "$tmp_file"
chmod 755 "$tmp_file"
mv -f "$tmp_file" "$HOME/relay"

mkdir -p "$SERVICE_DIR"

cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Rel Service
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
Environment=RELAY_STOP_PORT=$relay_stop_port
ExecStart=%h/relay $relay_ip $relay_port $forward_ip $forward_port 30
Restart=always
RestartSec=3

[Install]
WantedBy=default.target
EOF

systemctl --user daemon-reload
systemctl --user --quiet enable relay.service
systemctl --user --quiet restart relay.service
