#!/usr/bin/env bash
set -euo pipefail

# AppLoad entry for the Couple · Day LAN dashboard on reMarkable 2.
# Installs NetSurf (via Vellum) and configures it as a full-screen e-ink dashboard.

DIR="$(cd "$(dirname "$0")" && pwd)"
if [[ -f "$DIR/.env" ]]; then
    set -a; . "$DIR/.env"; set +a
fi

DEVICE_IP="${REMARKABLE_IP:-10.11.99.1}"
DASHBOARD_URL="http://192.168.1.245:8090/family/"
APPLOAD="/home/root/xovi/exthome/appload"
SSH_ARGS=(-o ConnectTimeout=10 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null
          -o ClearAllForwardings=yes -o ControlMaster=auto
          -o ControlPath="${TMPDIR:-/tmp}/rm-appload-ssh-%h" -o ControlPersist=60)

if [[ -n "${REMARKABLE_PASS:-}" ]]; then
    command -v sshpass >/dev/null 2>&1 || { echo "ERROR: sshpass required" >&2; exit 1; }
    export SSHPASS="$REMARKABLE_PASS"
    ssh_cmd() { sshpass -e ssh "${SSH_ARGS[@]}" "root@${DEVICE_IP}" "$@"; }
    scp_to() { sshpass -e scp "${SSH_ARGS[@]}" "$1" "root@${DEVICE_IP}:$2"; }
else
    ssh_cmd() { ssh "${SSH_ARGS[@]}" "root@${DEVICE_IP}" "$@"; }
    scp_to() { scp "${SSH_ARGS[@]}" "$1" "root@${DEVICE_IP}:$2"; }
fi

# Vellum installs NetSurf + its AppLoad manifest and icons, and VNSee-QTFB
# (VNC client for running Chromium/modern web apps on a host machine).
if ! ssh_cmd "test -x /home/root/.vellum/bin/vellum"; then
    echo "Installing Vellum..."
    ssh_cmd 'cd /tmp && wget -q --no-check-certificate -O bootstrap.sh https://github.com/vellum-dev/vellum-cli/releases/latest/download/bootstrap.sh && echo "ae062f89dad4e3d5e6e44c1314293d966013a0d75a875e689503a5d005a61b53  bootstrap.sh" | sha256sum -c && sh bootstrap.sh'
fi
ssh_cmd '/home/root/.vellum/bin/vellum add netsurf appload vnsee-qtfb'

# Default start page and e-ink font scale (150% = legible on the 226 dpi panel).
ssh_cmd "sed -i 's|^homepage_url:.*|homepage_url:${DASHBOARD_URL}|' ${APPLOAD}/netsurf/res/Choices"
ssh_cmd "sed -i 's|^scale:.*|scale:150|' ${APPLOAD}/netsurf/res/Choices"
ssh_cmd "mkdir -p /home/root/.netsurf && sed -i 's|^homepage_url:.*|homepage_url:${DASHBOARD_URL}|' /home/root/.netsurf/Choices 2>/dev/null || echo 'homepage_url:${DASHBOARD_URL}' > /home/root/.netsurf/Choices"

# NetSurf supports flex but not CSS grid; native e-ink overrides live in default.css.
# Re-apply after deploy.sh or vellum upgrade, which replace NetSurf's res/.
scp_to "$DIR/couple-day.css" "/tmp/couple-day.css"
ssh_cmd '
set -e
CSS=/home/root/xovi/exthome/appload/netsurf/res/default.css
sed -i "/^\/\* BEGIN couple-day e-ink overrides \*\//,\/^\/\* END couple-day e-ink overrides \*\//d" "$CSS"
{
  echo "/* BEGIN couple-day e-ink overrides */"
  cat /tmp/couple-day.css
  echo "/* END couple-day e-ink overrides */"
} >> "$CSS"
rm -f /tmp/couple-day.css
'

# Dedicated AppLoad entry: opens the dashboard full-screen in one tap, with
# NetSurf's URL toolbar hidden (the general NetSurf entry keeps its toolbar).
scp_to "$DIR/couple-day-icon.png" "/tmp/couple-day-icon.png"
ssh_cmd '
set -e
APP=/home/root/xovi/exthome/appload/couple-day
mkdir -p "$APP/home/.netsurf"
cp /tmp/couple-day-icon.png "$APP/icon.png"
rm -f /tmp/couple-day-icon.png
sed -e "s|^fb_toolbar_size:.*|fb_toolbar_size:0|" \
    -e "s|^fb_furniture_size:.*|fb_furniture_size:18|" \
    /home/root/xovi/exthome/appload/netsurf/res/Choices > "$APP/home/.netsurf/Choices"
echo "fb_toolbar_layout:q" >> "$APP/home/.netsurf/Choices"
'
ssh_cmd "cat > ${APPLOAD}/couple-day/external.manifest.json <<'EOS'
{
  \"name\": \"Couple · Day\",
  \"application\": \"${APPLOAD}/netsurf/netsurf\",
  \"workingDirectory\": \"${APPLOAD}/netsurf\",
  \"args\": [\"${DASHBOARD_URL}\"],
  \"aspectRatio\": \"original\",
  \"disablesWindowedMode\": true,
  \"qtfb\": true,
  \"environment\": {
    \"LD_PRELOAD\": \"/home/root/shims/qtfb-shim.so\",
    \"QTFB_SHIM_RESPECT_APP_REFRESH_MODES\": \"true\",
    \"QTFB_SHIM_RESPECT_FULL_REFRESH_REQUESTS\": \"true\",
    \"QTFB_SHIM_MODEL\": \"RM1\",
    \"HOME\": \"${APPLOAD}/couple-day/home\",
    \"NETSURFRES\": \"${APPLOAD}/netsurf/res\"
  }
}
EOS"

# AppLoad needs its QML hashtable rebuilt against xochitl after extension changes.
echo "Rebuilding hashtable and restarting xovi (screen may go blank for ~1 min)..."
ssh_cmd "/home/root/xovi/rebuild_hashtable"
ssh_cmd "/home/root/xovi/start </dev/null >/tmp/xovi-start.log 2>&1 &"

echo "Done. On the tablet: sidebar -> AppLoad -> Couple · Day."
