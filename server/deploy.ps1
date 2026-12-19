param(
  [string]$KeyPath = (Join-Path $HOME '.ssh\id_ed25519'),
  [string]$Server = '<user>@<vps-ip>',
  [string]$ServiceFile = (Join-Path $PSScriptRoot 'nongda_service.py'),
  [string]$TokenCopy = (Join-Path $PSScriptRoot 'admin_token.txt'),
  [switch]$SkipNginx,
  [switch]$SkipService
)

$ErrorActionPreference = 'Stop'
$sshOpts = @('-i', $KeyPath, '-o', 'StrictHostKeyChecking=no', '-o', 'BatchMode=yes')
$scpOpts = @('-i', $KeyPath, '-o', 'StrictHostKeyChecking=no', '-o', 'BatchMode=yes')

function Invoke-RemoteScript([string]$script) {
  $script = $script -replace "`r`n", "`n"
  $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($script))
  & ssh @sshOpts $Server "echo $b64 | base64 -d > /tmp/nongda_step.sh; bash /tmp/nongda_step.sh"
  if ($LASTEXITCODE -ne 0) { throw "remote script failed: exit $LASTEXITCODE" }
}

if (-not $SkipService) {
  if (-not (Test-Path $ServiceFile)) { throw "service file not found: $ServiceFile" }
  & scp @scpOpts $ServiceFile "${Server}:/tmp/nongda_service.py"
  if ($LASTEXITCODE -ne 0) { throw 'scp failed' }

  Invoke-RemoteScript @'
set -e
mkdir -p /opt/nongda/app /opt/nongda/data /opt/nongda/data/feedback /opt/nongda/apk /opt/nongda/logs
if ! id nongda >/dev/null 2>&1; then
  useradd -r -d /opt/nongda -s /sbin/nologin nongda
fi
install -m 644 /tmp/nongda_service.py /opt/nongda/app/nongda_service.py
python3 -m py_compile /opt/nongda/app/nongda_service.py
if [ ! -s /opt/nongda/data/admin_token ]; then
  python3 -c "import secrets; print(secrets.token_hex(16))" > /opt/nongda/data/admin_token
fi
chmod 600 /opt/nongda/data/admin_token
chown -R nongda:nongda /opt/nongda
chmod 755 /opt/nongda /opt/nongda/data /opt/nongda/apk /opt/nongda/logs
chmod 755 /opt/nongda/data/feedback
find /opt/nongda/apk -type f -exec chmod 644 {} + 2>/dev/null || true

cat > /etc/systemd/system/nongda.service <<'EOF'
[Unit]
Description=Nongda campus app update/feedback/stats service
After=network.target

[Service]
Type=simple
User=nongda
Group=nongda
WorkingDirectory=/opt/nongda/app
ExecStart=/usr/bin/python3 /opt/nongda/app/nongda_service.py
Restart=always
RestartSec=2
Environment=PYTHONUNBUFFERED=1

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable nongda
systemctl restart nongda
sleep 1
systemctl is-active nongda
ss -lntp | grep 8790 || true
'@
}

if (-not $SkipNginx) {
  Invoke-RemoteScript @'
set -e
CONF=/etc/nginx/conf.d/fufubot-443.conf
if grep -q "location \^~ /nongda/" "$CONF"; then
  echo "nginx: nongda locations already present"
else
  TS=$(date +%Y%m%d-%H%M%S)
  cp -a "$CONF" "$CONF.bak-nongda-$TS"
  python3 - "$CONF" <<'PY'
import io
import sys
p = sys.argv[1]
s = io.open(p, encoding="utf-8").read()
anchor = "    location / { return 444; }"
block = (
    "    location ^~ /nongda/ {\n"
    "        proxy_pass http://127.0.0.1:8790;\n"
    "        client_max_body_size 16m;\n"
    "        proxy_read_timeout 60s;\n"
    "    }\n"
    "    location ^~ /nongda/download/ {\n"
    "        alias /opt/nongda/apk/;\n"
    "    }\n\n"
)
if "location ^~ /nongda/" in s:
    sys.exit(0)
if s.count(anchor) != 1:
    sys.stderr.write("anchor not found or not unique\n")
    sys.exit(1)
s = s.replace(anchor, block + anchor, 1)
io.open(p, "w", encoding="utf-8").write(s)
PY
  nginx -t
  nginx -s reload
fi
grep -n "nongda" "$CONF" || true
'@
}

$token = (& ssh @sshOpts $Server "cat /opt/nongda/data/admin_token").Trim()
if ($token -notmatch '^[0-9a-f]{32}$') {
  Write-Warning "admin_token format unexpected (length $($token.Length))"
} else {
  $dir = Split-Path -Parent $TokenCopy
  if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
  [IO.File]::WriteAllText($TokenCopy, $token + "`n", (New-Object Text.UTF8Encoding($false)))
  Write-Host "token copied to $TokenCopy"
}

Write-Host "deploy done"
