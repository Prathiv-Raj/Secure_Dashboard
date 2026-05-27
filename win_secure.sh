#!/bin/bash

# ─────────────────────────────────────────
#   Adamsbridge Startup Script
#   ZAP + CORS Proxy + File Server
# ─────────────────────────────────────────

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

DESKTOP="/mnt/c/Users/welc0meluve/Desktop"

echo ""
echo -e "${BLUE}╔══════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║        Adamsbridge Startup Script        ║${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════╝${NC}"
echo ""

# ── STEP 1: Clean old containers ──────────
echo -e "${YELLOW}[1/4] Cleaning old Docker containers...${NC}"
docker stop zap 2>/dev/null
docker rm zap 2>/dev/null
echo -e "${GREEN}      Done.${NC}"
echo ""

# ── STEP 2: Start ZAP ─────────────────────
echo -e "${YELLOW}[2/4] Starting ZAP Docker container...${NC}"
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
  echo -e "${RED}      Failed to start ZAP!${NC}"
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

# ── STEP 3: Start CORS Proxy ──────────────
echo -e "${YELLOW}[3/4] Starting CORS proxy on port 8181...${NC}"
pkill -f "cors_proxy.py" 2>/dev/null
sleep 1

cat > /tmp/cors_proxy.py << 'EOF'
from http.server import HTTPServer, BaseHTTPRequestHandler
import urllib.request

class P(BaseHTTPRequestHandler):
    def do_GET(self):
        try:
            d = urllib.request.urlopen('http://localhost:8080' + self.path).read()
            self.send_response(200)
            self.send_header('Access-Control-Allow-Origin', '*')
            self.send_header('Content-Type', 'application/json')
            self.end_headers()
            self.wfile.write(d)
        except:
            self.send_response(500)
            self.end_headers()

    def do_OPTIONS(self):
        self.send_response(200)
        self.send_header('Access-Control-Allow-Origin', '*')
        self.send_header('Access-Control-Allow-Methods', 'GET,POST,OPTIONS')
        self.send_header('Access-Control-Allow-Headers', '*')
        self.end_headers()

    def log_message(self, *a):
        pass

HTTPServer(('0.0.0.0', 8181), P).serve_forever()
EOF

python3 /tmp/cors_proxy.py &
PROXY_PID=$!
sleep 1

if kill -0 $PROXY_PID 2>/dev/null; then
  echo -e "${GREEN}      CORS proxy running on port 8181 (PID: $PROXY_PID)${NC}"
else
  echo -e "${RED}      Failed to start CORS proxy!${NC}"
  exit 1
fi
echo ""

# ── STEP 4: Update HTML files to use proxy ──
echo -e "${YELLOW}[4/5] Updating HTML files to use CORS proxy...${NC}"
WSL_IP=$(hostname -I | awk '{print $1}')

for f in "$DESKTOP/adamsbridge-scans.html" "$DESKTOP/adamsbridge-vulnerabilities.html"; do
  if [ -f "$f" ]; then
    sed -i "s|const ZAP = '.*'|const ZAP = 'http://${WSL_IP}:8181'|g" "$f"
    echo -e "${GREEN}      Updated: $(basename $f)${NC}"
  fi
done
echo ""

# ── STEP 5: Start File Server ─────────────
echo -e "${YELLOW}[5/5] Starting file server on port 3000...${NC}"
pkill -f "http.server 3000" 2>/dev/null
sleep 1

python3 -m http.server 3000 --bind 0.0.0.0 --directory "$DESKTOP" &
SERVER_PID=$!
sleep 1

if kill -0 $SERVER_PID 2>/dev/null; then
  echo -e "${GREEN}      File server running on port 3000 (PID: $SERVER_PID)${NC}"
else
  echo -e "${RED}      Failed to start file server!${NC}"
  exit 1
fi
echo ""

# ── Print URLs ────────────────────────────
echo -e "${BLUE}╔══════════════════════════════════════════════════════════════╗${NC}"
echo -e "${BLUE}║                   ALL SERVICES READY                        ║${NC}"
echo -e "${BLUE}╠══════════════════════════════════════════════════════════════╣${NC}"
echo -e "${BLUE}║${NC}  ZAP API    : ${GREEN}http://localhost:8080${NC}"
echo -e "${BLUE}║${NC}  CORS Proxy : ${GREEN}http://${WSL_IP}:8181${NC}"
echo -e "${BLUE}║${NC}  Files      : ${GREEN}http://${WSL_IP}:3000${NC}"
echo -e "${BLUE}╠══════════════════════════════════════════════════════════════╣${NC}"
echo -e "${BLUE}║${NC}  Dashboard  : ${GREEN}http://${WSL_IP}:3000/adamsbridge-dashboard.html${NC}"
echo -e "${BLUE}║${NC}  Targets    : ${GREEN}http://${WSL_IP}:3000/adamsbridge-targets.html${NC}"
echo -e "${BLUE}║${NC}  Scans      : ${GREEN}http://${WSL_IP}:3000/adamsbridge-scans.html${NC}"
echo -e "${BLUE}║${NC}  Vulns      : ${GREEN}http://${WSL_IP}:3000/adamsbridge-vulnerabilities.html${NC}"
echo -e "${BLUE}║${NC}  Reports    : ${GREEN}http://${WSL_IP}:3000/adamsbridge-reports.html${NC}"
echo -e "${BLUE}║${NC}  About      : ${GREEN}http://${WSL_IP}:3000/adamsbridge-about.html${NC}"
echo -e "${BLUE}╚══════════════════════════════════════════════════════════════╝${NC}"
echo ""
echo -e "${YELLOW}  Open any link above in your Windows browser.${NC}"
echo -e "${YELLOW}  Press Ctrl+C to stop all services.${NC}"
echo ""

# ── Graceful shutdown ─────────────────────
trap "
  echo ''
  echo -e '${RED}Stopping all services...${NC}'
  kill $PROXY_PID $SERVER_PID 2>/dev/null
  docker stop zap 2>/dev/null
  docker rm zap 2>/dev/null
  echo -e '${GREEN}All stopped. Goodbye!${NC}'
  exit 0
" SIGINT SIGTERM

wait
