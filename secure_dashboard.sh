#!/bin/bash

# ─────────────────────────────────────────────────────────────
#   Secure_Dashboard Startup Script
#   ZAP + CORS Proxy + File Server
# ─────────────────────────────────────────────────────────────

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

# ── Auto-detect script directory (works from any location) ────
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# ── Auto-detect WSL IP ────────────────────────────────────────
WSL_IP=$(hostname -I | awk '{print $1}')

echo ""
echo -e "${BLUE}╔══════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║       Secure_Dashboard Startup Script        ║${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${CYAN}  Project folder : ${SCRIPT_DIR}${NC}"
echo -e "${CYAN}  WSL IP         : ${WSL_IP}${NC}"
echo ""

# ── STEP 1: Clean old containers ──────────────────────────────
echo -e "${YELLOW}[1/5] Cleaning old Docker containers...${NC}"
docker stop zap 2>/dev/null
docker rm   zap 2>/dev/null
echo -e "${GREEN}      Done.${NC}"
echo ""

# ── STEP 2: Start ZAP ─────────────────────────────────────────
echo -e "${YELLOW}[2/5] Starting ZAP Docker container...${NC}"
docker run -d \
  -p 8080:8080 \
  --name zap \
  zaproxy/zap-stable \
  zap.sh -daemon \
  -host 0.0.0.0 \
  -port 8080 \
  -config api.disablekey=true \
  -config api.addrs.addr.name=.* \
  -config api.addrs.addr.regex=true > /dev/null 2>&1

if [ $? -eq 0 ]; then
  echo -e "${GREEN}      ZAP container started.${NC}"
else
  echo -e "${RED}      Failed to start ZAP! Is Docker running?${NC}"
  exit 1
fi

echo -e "${YELLOW}      Waiting for ZAP to be healthy...${NC}"
for i in $(seq 1 24); do
  sleep 5
  STATUS=$(docker inspect --format='{{.State.Health.Status}}' zap 2>/dev/null)
  echo -ne "${CYAN}      [ ${i}/24 ] Status: ${STATUS}...          \r${NC}"
  if [ "$STATUS" = "healthy" ]; then
    echo ""
    echo -e "${GREEN}      ZAP is healthy!${NC}"
    break
  fi
done
echo ""

# ── STEP 3: Kill any old proxy / server ───────────────────────
pkill -f "cors_proxy.py"   2>/dev/null
pkill -f "http.server 3000" 2>/dev/null
sleep 1

# ── STEP 4: Start CORS Proxy ──────────────────────────────────
echo -e "${YELLOW}[3/5] Starting CORS proxy on port 8181...${NC}"

# Write proxy script into project folder (always writable)
PROXY_FILE="${SCRIPT_DIR}/cors_proxy.py"

cat > "$PROXY_FILE" << 'PYEOF'
from http.server import HTTPServer, BaseHTTPRequestHandler
import urllib.request

class CORSProxy(BaseHTTPRequestHandler):
    def do_GET(self):
        try:
            req = urllib.request.urlopen('http://localhost:8080' + self.path)
            data = req.read()
            self.send_response(200)
            self.send_header('Access-Control-Allow-Origin', '*')
            self.send_header('Access-Control-Allow-Headers', '*')
            self.send_header('Content-Type', 'application/json')
            self.end_headers()
            self.wfile.write(data)
        except Exception as e:
            self.send_response(502)
            self.send_header('Access-Control-Allow-Origin', '*')
            self.end_headers()
            self.wfile.write(str(e).encode())

    def do_POST(self):
        length = int(self.headers.get('Content-Length', 0))
        body   = self.rfile.read(length)
        try:
            req  = urllib.request.Request('http://localhost:8080' + self.path, data=body)
            data = urllib.request.urlopen(req).read()
            self.send_response(200)
            self.send_header('Access-Control-Allow-Origin', '*')
            self.send_header('Content-Type', 'application/json')
            self.end_headers()
            self.wfile.write(data)
        except Exception as e:
            self.send_response(502)
            self.send_header('Access-Control-Allow-Origin', '*')
            self.end_headers()

    def do_OPTIONS(self):
        self.send_response(200)
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Access-Control-Allow-Methods', 'GET,POST,OPTIONS')
        self.send_header('Access-Control-Allow-Headers', '*')
        self.end_headers()

    def log_message(self, *args):
        pass  # suppress noisy logs

HTTPServer(('0.0.0.0', 8181), CORSProxy).serve_forever()
PYEOF

chmod +x "$PROXY_FILE"
python3 "$PROXY_FILE" &
PROXY_PID=$!
sleep 1

if kill -0 $PROXY_PID 2>/dev/null; then
  echo -e "${GREEN}      CORS proxy running on port 8181 (PID: $PROXY_PID)${NC}"
else
  echo -e "${RED}      Failed to start CORS proxy!${NC}"
  exit 1
fi
echo ""

# ── STEP 5: Start File Server from project folder ─────────────
echo -e "${YELLOW}[4/5] Starting file server on port 3000...${NC}"

# Python 3.7+ supports --directory; fallback: cd into folder
cd "$SCRIPT_DIR"
python3 -m http.server 3000 --bind 0.0.0.0 &
SERVER_PID=$!
sleep 1

if kill -0 $SERVER_PID 2>/dev/null; then
  echo -e "${GREEN}      File server running on port 3000 (PID: $SERVER_PID)${NC}"
else
  echo -e "${RED}      Failed to start file server!${NC}"
  exit 1
fi
echo ""

# ── STEP 6: Patch ZAP URLs in HTML files ──────────────────────
echo -e "${YELLOW}[5/5] Patching HTML files with current WSL IP...${NC}"

for f in "${SCRIPT_DIR}/scans.html" \
         "${SCRIPT_DIR}/vulnerabilities.html" \
         "${SCRIPT_DIR}/dashboard.html" \
         "${SCRIPT_DIR}/reports.html"; do
  if [ -f "$f" ]; then
    # Update the ZAP_URLS array's second entry to current WSL IP
    sed -i "s|'http://192\.[0-9.]*:8181'|'http://${WSL_IP}:8181'|g" "$f"
    sed -i "s|'http://192\.[0-9.]*:8080'|'http://${WSL_IP}:8080'|g" "$f"
    echo -e "${GREEN}      Patched : $(basename $f)${NC}"
  fi
done
echo ""

# ── Print Summary ─────────────────────────────────────────────
echo -e "${BLUE}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║                   ALL SERVICES READY                        ║${NC}"
echo -e "${BLUE}╠══════════════════════════════════════════════════════════════╣${NC}"
echo -e "${BLUE}║${NC}  ZAP API    : ${GREEN}http://localhost:8080${NC}"
echo -e "${BLUE}║${NC}  CORS Proxy : ${GREEN}http://${WSL_IP}:8181${NC}"
echo -e "${BLUE}║${NC}  Files      : ${GREEN}http://${WSL_IP}:3000${NC}"
echo -e "${BLUE}╠══════════════════════════════════════════════════════════════╣${NC}"
echo -e "${BLUE}║${NC}  Dashboard  : ${GREEN}http://${WSL_IP}:3000/dashboard.html${NC}"
echo -e "${BLUE}║${NC}  Targets    : ${GREEN}http://${WSL_IP}:3000/targets.html${NC}"
echo -e "${BLUE}║${NC}  Scans      : ${GREEN}http://${WSL_IP}:3000/scans.html${NC}"
echo -e "${BLUE}║${NC}  Vulns      : ${GREEN}http://${WSL_IP}:3000/vulnerabilities.html${NC}"
echo -e "${BLUE}║${NC}  Reports    : ${GREEN}http://${WSL_IP}:3000/reports.html${NC}"
echo -e "${BLUE}║${NC}  About      : ${GREEN}http://${WSL_IP}:3000/about.html${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${YELLOW}  Open any link above in your Windows browser.${NC}"
echo -e "${YELLOW}  Press Ctrl+C to stop all services.${NC}"
echo ""

# ── Graceful shutdown on Ctrl+C ───────────────────────────────
cleanup() {
  echo ""
  echo -e "${RED}  Stopping all services...${NC}"
  kill $PROXY_PID  2>/dev/null
  kill $SERVER_PID 2>/dev/null
  docker stop zap  2>/dev/null
  docker rm   zap  2>/dev/null
  echo -e "${GREEN}  All stopped. Goodbye!${NC}"
  exit 0
}
trap cleanup SIGINT SIGTERM

# Keep script alive (tail the file server logs)
wait $SERVER_PID
