#!/bin/bash

# =========================================
# Tunnel Manager - Unified SIT + GRE
# =========================================

set -e

# ---------- Lock ----------
exec 9>/tmp/tunnel-manager.lock
flock -n 9 || { echo "Another instance is running"; exit 1; }

# ---------- Directories ----------
BASE_DIR="/root/vpsTools"

SIT_DIR="$BASE_DIR/sit-tunnels"
SIT_UP_DIR="$SIT_DIR/up"
SIT_DOWN_DIR="$SIT_DIR/down"
SIT_SYSTEMD_DIR="$SIT_DIR/systemd"

GRE_DIR="$BASE_DIR/gre-tunnels"
GRE_UP_DIR="$GRE_DIR/up"
GRE_DOWN_DIR="$GRE_DIR/down"
GRE_SYSTEMD_DIR="$GRE_DIR/systemd"

mkdir -p \
"$SIT_UP_DIR" "$SIT_DOWN_DIR" "$SIT_SYSTEMD_DIR" \
"$GRE_UP_DIR" "$GRE_DOWN_DIR" "$GRE_SYSTEMD_DIR"

# =========================================
# RANDOM IP GENERATOR
# =========================================

generate_random_ipv4_range() {
    RANGE=$((RANDOM % 3))
    case $RANGE in
        0) OCT1=10
           OCT2=$((RANDOM % 256))
           OCT3=$((RANDOM % 256)) ;;
        1) OCT1=172
           OCT2=$((RANDOM % 16 + 16))
           OCT3=$((RANDOM % 256)) ;;
        2) OCT1=192
           OCT2=168
           OCT3=$((RANDOM % 256)) ;;
    esac
    echo "$OCT1.$OCT2.$OCT3.0/24"
}

generate_random_ipv6_range() {
    HEX() { printf '%x' $((RANDOM % 65536)); }
    echo "fd$(HEX):$(HEX):$(HEX):$(HEX)::/64"
}

# =========================================
# SIT FUNCTIONS
# =========================================


add_sit_tunnel() {
    local TUN REMOTE LOCAL IPV6 MTU
    if [ "$#" -ge 4 ]; then
        TUN="$1"; REMOTE="$2"; LOCAL="$3"; IPV6="$4"; MTU="${5:-1420}"
    else
        read -p "Tunnel name (e.g. sit1): " TUN
        read -p "Remote IPv4: " REMOTE
        read -p "Local IPv4: " LOCAL
        read -p "IPv6 address (with /64): " IPV6
        read -p "MTU [1420]: " MTU
        MTU=${MTU:-1420}
    fi

    UP_SCRIPT="$SIT_UP_DIR/$TUN.sh"
    DOWN_SCRIPT="$SIT_DOWN_DIR/$TUN.sh"
    SERVICE_FILE="/etc/systemd/system/sit-$TUN.service"

    cat > "$UP_SCRIPT" <<EOF
#!/bin/bash
ip tunnel del $TUN 2>/dev/null || true
ip tunnel add $TUN mode sit remote $REMOTE local $LOCAL ttl 255
ip link set dev $TUN mtu $MTU
ip link set dev $TUN up
ip -6 addr replace $IPV6 dev $TUN
EOF

    cat > "$DOWN_SCRIPT" <<EOF
#!/bin/bash
ip tunnel del $TUN 2>/dev/null || true
EOF

    chmod +x "$UP_SCRIPT" "$DOWN_SCRIPT"

    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=SIT Tunnel $TUN
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$UP_SCRIPT
ExecStop=$DOWN_SCRIPT
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable "sit-$TUN.service"
    systemctl start "sit-$TUN.service"
    echo "SIT tunnel '$TUN' created and enabled."
}

edit_sit_tunnel() {
    local TUN REMOTE LOCAL IPV6 MTU UP_SCRIPT DOWN_SCRIPT
    if [ "$#" -ge 4 ]; then
        TUN="$1"; REMOTE="$2"; LOCAL="$3"; IPV6="$4"; MTU="${5:-1420}"
        UP_SCRIPT="$SIT_UP_DIR/$TUN.sh"
        DOWN_SCRIPT="$SIT_DOWN_DIR/$TUN.sh"
    else
        echo "Available SIT tunnels:"
        mapfile -t TUNNELS < <(ls "$SIT_UP_DIR" 2>/dev/null | sed 's/\.sh$//')
        [ ${#TUNNELS[@]} -eq 0 ] && { echo "No SIT tunnels found."; return; }
        for i in "${!TUNNELS[@]}"; do printf "%d) %s\n" $((i+1)) "${TUNNELS[$i]}"; done
        read -p "Select tunnel number to edit: " SEL_NUM
        TUN="${TUNNELS[$((SEL_NUM-1))]}"
        [ -z "$TUN" ] && { echo "Invalid selection."; return; }

        UP_SCRIPT="$SIT_UP_DIR/$TUN.sh"
        REMOTE=$(grep "ip tunnel add $TUN" "$UP_SCRIPT" | sed -n 's/.*remote \([^ ]*\) local.*/\1/p')
        LOCAL=$(grep "ip tunnel add $TUN" "$UP_SCRIPT" | sed -n 's/.*local \([^ ]*\) ttl.*/\1/p')
        MTU=$(grep "ip link set dev $TUN mtu" "$UP_SCRIPT" | awk '{print $7}')
        IPV6=$(grep "ip -6 addr replace" "$UP_SCRIPT" | awk '{print $5}')
        REMOTE=${REMOTE:-""}; LOCAL=${LOCAL:-""}; IPV6=${IPV6:-"::1/64"}; MTU=${MTU:-1420}

        while true; do
            echo ""
            echo "Editing tunnel '$TUN'. Current values:"
            echo "1) Remote IPv4: $REMOTE"
            echo "2) Local IPv4:  $LOCAL"
            echo "3) IPv6:        $IPV6"
            echo "4) MTU:         $MTU"
            echo "0) Finish editing"
            read -p "Select field to edit: " FIELD
            case $FIELD in
                1) read -p "New Remote IPv4 [$REMOTE]: " NEW_REMOTE; REMOTE=${NEW_REMOTE:-$REMOTE} ;;
                2) read -p "New Local IPv4 [$LOCAL]: " NEW_LOCAL; LOCAL=${NEW_LOCAL:-$LOCAL} ;;
                3) read -p "New IPv6 [$IPV6]: " NEW_IPV6; IPV6=${NEW_IPV6:-$IPV6} ;;
                4) read -p "New MTU [$MTU]: " NEW_MTU; MTU=${NEW_MTU:-$MTU} ;;
                0) break ;;
                *) echo "Invalid choice" ;;
            esac
        done
    fi

    DOWN_SCRIPT="$SIT_DOWN_DIR/$TUN.sh"
    cat > "$UP_SCRIPT" <<EOF
#!/bin/bash
ip tunnel del $TUN 2>/dev/null || true
ip tunnel add $TUN mode sit remote $REMOTE local $LOCAL ttl 255
ip link set dev $TUN mtu $MTU
ip link set dev $TUN up
ip -6 addr replace $IPV6 dev $TUN
EOF

    chmod +x "$UP_SCRIPT" "$DOWN_SCRIPT"
    systemctl daemon-reload
    systemctl restart "sit-$TUN.service"
    echo "SIT tunnel '$TUN' updated successfully."
}

delete_sit_tunnel() {
    local TUN SERVICE DOWN_SCRIPT
    if [ "$#" -ge 1 ]; then
        TUN="$1"
    else
        echo "Available SIT tunnels:"
        mapfile -t TUNNELS < <(ls "$SIT_UP_DIR" 2>/dev/null | sed 's/\.sh$//')
        [ ${#TUNNELS[@]} -eq 0 ] && { echo "No SIT tunnels found."; return; }
        for i in "${!TUNNELS[@]}"; do printf "%d) %s\n" $((i+1)) "${TUNNELS[$i]}"; done
        read -p "Select tunnel number to delete: " DEL_NUM
        TUN="${TUNNELS[$((DEL_NUM-1))]}"
        [ -z "$TUN" ] && { echo "Invalid selection."; return; }
        read -p "Are you sure you want to delete '$TUN'? [y/N]: " CONF
        [[ "$CONF" != "y" ]] && return
    fi
    SERVICE="sit-$TUN.service"
    DOWN_SCRIPT="$SIT_DOWN_DIR/$TUN.sh"
    systemctl stop "$SERVICE" 2>/dev/null || true
    systemctl disable "$SERVICE" 2>/dev/null || true
    "$DOWN_SCRIPT" 2>/dev/null || true
    rm -f "/etc/systemd/system/$SERVICE" "$SIT_UP_DIR/$TUN.sh" "$SIT_DOWN_DIR/$TUN.sh"
    systemctl daemon-reload
    echo "SIT tunnel '$TUN' deleted."
}

sit_menu() {
    while true; do
        echo ""
        echo "==== SIT Tunnel Manager ===="
        echo "1) Add new tunnel"
        echo "2) Delete tunnel"
        echo "3) Edit tunnel"
        echo "0) Back"
        read -p "Choose: " CH
        case $CH in
            1) add_sit_tunnel ;;
            2) delete_sit_tunnel ;;
            3) edit_sit_tunnel ;;
            0) break ;;
            *) echo "Invalid choice" ;;
        esac
    done
}

# =========================================
# GRE FUNCTIONS
# =========================================

add_gre_tunnel() {
    local TUN LOCAL REMOTE RANGE
    if [ "$#" -ge 4 ]; then
        TUN="$1"; REMOTE="$2"; LOCAL="$3"; RANGE="$4"
    else
        read -p "Tunnel name (e.g. gre1): " TUN
        read -p "Local IPv4 Range (e.g. 192.168.10.0/24): " RANGE
        read -p "Local IPv4: " LOCAL
        read -p "Remote IPv4: " REMOTE
    fi

    UP_SCRIPT="$GRE_UP_DIR/$TUN.sh"
    DOWN_SCRIPT="$GRE_DOWN_DIR/$TUN.sh"
    SERVICE_FILE="/etc/systemd/system/gre-$TUN.service"

    cat > "$UP_SCRIPT" <<EOF
#!/bin/bash
ip tunnel del $TUN 2>/dev/null || true
ip tunnel add $TUN mode gre local $LOCAL remote $REMOTE ttl 255
ip addr add $RANGE dev $TUN
ip link set $TUN up
EOF

    cat > "$DOWN_SCRIPT" <<EOF
#!/bin/bash
ip tunnel del $TUN 2>/dev/null || true
EOF

    chmod +x "$UP_SCRIPT" "$DOWN_SCRIPT"

    cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=GRE Tunnel $TUN
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=$UP_SCRIPT
ExecStop=$DOWN_SCRIPT
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable "gre-$TUN.service"
    systemctl start "gre-$TUN.service"
    echo "GRE tunnel '$TUN' created and enabled."
}

edit_gre_tunnel() {
    local TUN LOCAL REMOTE RANGE UP_SCRIPT DOWN_SCRIPT
    if [ "$#" -ge 4 ]; then
        TUN="$1"; REMOTE="$2"; LOCAL="$3"; RANGE="$4"
        UP_SCRIPT="$GRE_UP_DIR/$TUN.sh"
        DOWN_SCRIPT="$GRE_DOWN_DIR/$TUN.sh"
    else
        echo "Available GRE tunnels:"
        mapfile -t TUNNELS < <(ls "$GRE_UP_DIR" 2>/dev/null | sed 's/\.sh$//')
        [ ${#TUNNELS[@]} -eq 0 ] && { echo "No GRE tunnels found."; return; }
        for i in "${!TUNNELS[@]}"; do printf "%d) %s\n" $((i+1)) "${TUNNELS[$i]}"; done
        read -p "Select tunnel number to edit: " SEL_NUM
        TUN="${TUNNELS[$((SEL_NUM-1))]}"
        [ -z "$TUN" ] && { echo "Invalid selection."; return; }

        UP_SCRIPT="$GRE_UP_DIR/$TUN.sh"
        LOCAL=$(grep "ip tunnel add $TUN" "$UP_SCRIPT" | sed -n 's/.*local \([^ ]*\) remote.*/\1/p')
        REMOTE=$(grep "ip tunnel add $TUN" "$UP_SCRIPT" | sed -n 's/.*remote \([^ ]*\) ttl.*/\1/p')
        RANGE=$(grep "ip addr add" "$UP_SCRIPT" | awk '{print $4}')
        LOCAL=${LOCAL:-""}; REMOTE=${REMOTE:-""}; RANGE=${RANGE:-""}

        while true; do
            echo ""
            echo "Editing GRE tunnel '$TUN'. Current values:"
            echo "1) Local IPv4:  $LOCAL"
            echo "2) Remote IPv4: $REMOTE"
            echo "3) Range:       $RANGE"
            echo "0) Finish editing"
            read -p "Select field to edit: " FIELD
            case $FIELD in
                1) read -p "New Local IPv4 [$LOCAL]: " NEW_LOCAL; LOCAL=${NEW_LOCAL:-$LOCAL} ;;
                2) read -p "New Remote IPv4 [$REMOTE]: " NEW_REMOTE; REMOTE=${NEW_REMOTE:-$REMOTE} ;;
                3) read -p "New Range [$RANGE]: " NEW_RANGE; RANGE=${NEW_RANGE:-$RANGE} ;;
                0) break ;;
                *) echo "Invalid choice" ;;
            esac
        done
    fi

    DOWN_SCRIPT="$GRE_DOWN_DIR/$TUN.sh"
    cat > "$UP_SCRIPT" <<EOF
#!/bin/bash
ip tunnel del $TUN 2>/dev/null || true
ip tunnel add $TUN mode gre local $LOCAL remote $REMOTE ttl 255
ip addr add $RANGE dev $TUN
ip link set $TUN up
EOF

    chmod +x "$UP_SCRIPT" "$DOWN_SCRIPT"
    systemctl daemon-reload
    systemctl restart "gre-$TUN.service"
    echo "GRE tunnel '$TUN' updated successfully."
}

delete_gre_tunnel() {
    local TUN SERVICE DOWN_SCRIPT
    if [ "$#" -ge 1 ]; then
        TUN="$1"
    else
        echo "Available GRE tunnels:"
        mapfile -t TUNNELS < <(ls "$GRE_UP_DIR" 2>/dev/null | sed 's/\.sh$//')
        [ ${#TUNNELS[@]} -eq 0 ] && { echo "No GRE tunnels found."; return; }
        for i in "${!TUNNELS[@]}"; do printf "%d) %s\n" $((i+1)) "${TUNNELS[$i]}"; done
        read -p "Select tunnel number to delete: " DEL_NUM
        TUN="${TUNNELS[$((DEL_NUM-1))]}"
        [ -z "$TUN" ] && { echo "Invalid selection."; return; }
        read -p "Are you sure you want to delete '$TUN'? [y/N]: " CONF
        [[ "$CONF" != "y" ]] && return
    fi
    SERVICE="gre-$TUN.service"
    DOWN_SCRIPT="$GRE_DOWN_DIR/$TUN.sh"
    systemctl stop "$SERVICE" 2>/dev/null || true
    systemctl disable "$SERVICE" 2>/dev/null || true
    "$DOWN_SCRIPT" 2>/dev/null || true
    rm -f "/etc/systemd/system/$SERVICE" "$GRE_UP_DIR/$TUN.sh" "$GRE_DOWN_DIR/$TUN.sh"
    systemctl daemon-reload
    echo "GRE tunnel '$TUN' deleted."
}
gre_menu() {
    while true; do
        echo ""
        echo "==== GRE Tunnel Manager ===="
        echo "1) Add new tunnel"
        echo "2) Delete tunnel"
        echo "3) Edit tunnel"
        echo "0) Back"
        read -p "Choose: " CH
        case $CH in
            1) add_gre_tunnel ;;
            2) delete_gre_tunnel ;;
            3) edit_gre_tunnel ;;
            0) break ;;
            *) echo "Invalid choice" ;;
        esac
    done
}

# =========================================
# COMMAND-LINE ARGUMENT PARSING
# =========================================

if [ $# -ge 1 ]; then
    case $1 in
        sit)
            case $2 in
                add) add_sit_tunnel "${@:3}" ; exit ;;
                edit) edit_sit_tunnel "${@:3}" ; exit ;;
                delete) delete_sit_tunnel "${@:3}" ; exit ;;
                *) echo "Usage: $0 sit {add|edit|delete} ..." ; exit 1 ;;
            esac ;;
        gre)
            case $2 in
                add) add_gre_tunnel "${@:3}" ; exit ;;
                edit) edit_gre_tunnel "${@:3}" ; exit ;;
                delete) delete_gre_tunnel "${@:3}" ; exit ;;
                *) echo "Usage: $0 gre {add|edit|delete} ..." ; exit 1 ;;
            esac ;;
    esac
fi
# =========================================
# MAIN MENU
# =========================================

while true; do
    echo ""
    echo "==== Tunnel Manager ===="
    echo "1) SIT Tunnels"
    echo "2) GRE Tunnels"
    echo "3) Generate random Local IPv4 Range"
    echo "4) Generate random Local IPv6 Range (/64)"
    echo "0) Exit"
    read -p "Choose: " MAIN_CH
    case $MAIN_CH in
        1) sit_menu ;;
        2) gre_menu ;;
        3) echo "Random Local IPv4 Range: $(generate_random_ipv4_range)" ;;
        4) echo "Random Local IPv6 Range: $(generate_random_ipv6_range)" ;;
        0) exit ;;
        *) echo "Invalid choice" ;;
    esac
done
