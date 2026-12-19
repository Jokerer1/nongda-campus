#!/bin/bash
# 农大校园后端自测脚本（在 VPS 上执行，使用已部署的服务与 nginx）
set -u
T=$(cat /opt/nongda/data/admin_token)
A="X-Nongda-Admin: $T"
C="curl -sk --resolve fufubot.xyz:443:127.0.0.1"
B="https://fufubot.xyz/nongda"
API="$B/api"
O=/tmp/ntest
mkdir -p $O
jget() { python3 -c "import sys,json;d=json.load(sys.stdin);print(eval(sys.argv[1],{'d':d}))" "$1"; }
T0=$(date +%s)000
T1=$((T0+1000)); T2=$((T0+2000)); T3=$((T0+3000))

echo "== 1 health via 443 (public host)"
$C -w ' HTTP:%{http_code}\n' "$API/admin/health"
echo "== 2 version (no release)"
$C "$API/version?v=81&d=test-dev-1" | tee $O/v0.json | jget "(d['versionCode'], d['hasUpdate'], d['rollout'])"
echo "== 3 config"
$C "$API/config?d=test-dev-1"; echo
echo "== 4 events batch"
$C -X POST "$API/events" -H 'Content-Type: application/json' -d '{"deviceId":"test-dev-1","sessionId":"sess-1","versionName":"1.7.35","versionCode":82,"model":"TestModel","os":"Android 15","androidSdk":35,"studentId":"2024test","name":"测试同学","items":[{"t":'$T0',"e":"app_open","props":{"coldMs":820}},{"t":'$T1',"e":"page_open","page":"home"},{"t":'$T2',"e":"action","page":"wallet","ok":true,"ms":350,"props":{"name":"update_click"}},{"t":'$T2',"e":"action","page":"wallet","ok":true,"ms":350,"props":{"name":"update_later"}},{"t":'$T3',"e":"api_error","page":"home","ok":false,"props":{"api":"timetable","code":"-1","msg":"x"}}]}'; echo
echo "== 4b events rejected >200 items"
python3 -c "import json;print(json.dumps({'deviceId':'test-dev-1','items':[{'e':'action'}]*201}))" > $O/big.json
$C -o /dev/null -w 'HTTP:%{http_code}\n' -X POST "$API/events" -H 'Content-Type: application/json' --data-binary @$O/big.json
echo "== 5 admin stats"
$C -H "$A" "$API/admin/stats?days=7" | tee $O/stats.json | jget "(d['dauToday'], d['usersToday'], d['mau'], d['newDevicesToday'], d['features'], d['startupMs'], d['errors'], d['updateClicks'], d['crashes'], d['feedback'], d['retention'])"
echo "== 6 feedback submit + attachment"
FB=$(python3 - <<'PY'
import json
png="iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
print(json.dumps({"deviceId":"test-dev-1","sessionId":"sess-1","versionName":"1.7.35","versionCode":82,"model":"TestModel","os":"Android 15","androidSdk":35,"studentId":"2024test","name":"测试同学","page":"sam","title":"测试反馈标题","content":"测试反馈内容","contact":"QQ 123","log":"line1\nline2","images":[{"name":"shot1.png","dataBase64":png}]}, ensure_ascii=False))
PY
)
$C -X POST "$API/feedback" -H 'Content-Type: application/json' --data-binary "$FB" | tee $O/fb.json; echo
FID=$(cat $O/fb.json | jget "d['id']")
echo "-- mine before update"
$C "$API/feedback/mine?deviceId=test-dev-1" | jget "[(i['id'],i['status'],i['reply']) for i in d['items']]"
echo "-- admin feedback list"
$C -H "$A" "$API/admin/feedback?limit=50" | jget "[(i['id'], i['title'], i['status'], i['hasLog'], i['images']) for i in d['items']]"
echo "-- attachments api"
$C -H "$A" "$API/admin/feedback/$FID/attachments" | tee $O/att.json | jget "(len(d['log']), d['images'])"
IMGURL=$(cat $O/att.json | jget "d['images'][0]")
curl -sk --resolve fufubot.xyz:443:127.0.0.1 -H "$A" -o $O/img.png -w 'attachment HTTP:%{http_code} bytes:%{size_download}\n' "https://fufubot.xyz$IMGURL"
file $O/img.png || true
echo "-- update status+reply"
$C -X POST -H "$A" -H 'Content-Type: application/json' "$API/admin/feedback/$FID" -d '{"status":"fixed","reply":"1.7.36 已修（测试）"}'; echo
echo "-- mine after update"
$C "$API/feedback/mine?deviceId=test-dev-1" | jget "[(i['id'],i['status'],i['reply']) for i in d['items']]"
echo "== 7 crash x2 same clientId"
CR='{"clientId":"cid-test-1","deviceId":"test-dev-1","sessionId":"sess-1","versionName":"1.7.35","versionCode":82,"model":"TestModel","os":"Android 15","androidSdk":35,"studentId":"2024test","name":"测试同学","message":"test crash","stack":"Error: test\n at x","context":{"k":"v"},"page":"home"}'
$C -X POST "$API/crash" -H 'Content-Type: application/json' -d "$CR"; echo
$C -X POST "$API/crash" -H 'Content-Type: application/json' -d "$CR"; echo
echo "== 8 admin users"
$C -H "$A" "$API/admin/users?days=7&limit=200" | tee $O/users.json | jget "(d['items'], d['anonymousDevices'])"
echo "== 9 wrong token"
$C -o /dev/null -w 'wrong-token HTTP:%{http_code}\n' -H 'X-Nongda-Admin: wrong-token-value' "$API/admin/stats"
echo "== 10 publish test version 999"
$C -X POST -H "$A" -H 'Content-Type: application/json' "$API/admin/version" -d '{"versionName":"9.9.9","versionCode":999,"apkUrl":"https://fufubot.xyz/nongda/download/test.apk","sha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","size":1,"changelog":["测试"],"mandatory":false,"rollout":100}'; echo
echo "-- version with rollout 100"
$C "$API/version?v=81&d=test-dev-1" | tee $O/v1.json | jget "(d['versionCode'], d['hasUpdate'], d['rollout'], d['mandatory'])"
echo "-- set rollout 0"
$C -X POST -H "$A" -H 'Content-Type: application/json' "$API/admin/config" -d '{"rollout":0}' | jget "(d['rollout'], d['minVersionCode'])"
$C "$API/version?v=81&d=test-dev-1" | jget "(d['versionCode'], d['hasUpdate'], d['rollout'])"
echo "-- set rollout 100 via config, notice+disabledFeatures"
$C -X POST -H "$A" -H 'Content-Type: application/json' "$API/admin/config" -d '{"notice":{"id":"n-test-1","text":"测试公告"},"disabledFeatures":["sam","library"],"minVersionCode":1,"rollout":100}' | jget "(d['notice'], d['disabledFeatures'], d['rollout'])"
$C "$API/version?v=81&d=test-dev-1" | jget "(d['hasUpdate'], d['rollout'], d['notice'], d['disabledFeatures'])"
echo "-- versionCode not greater -> 400"
$C -o /dev/null -w 'HTTP:%{http_code}\n' -X POST -H "$A" -H 'Content-Type: application/json' "$API/admin/version" -d '{"versionName":"x","versionCode":100,"apkUrl":"u","sha256":"","size":0,"changelog":[],"rollout":100}'
echo "== 11 cleanup test data"
$C -X POST -H "$A" -H 'Content-Type: application/json' "$API/admin/config" -d '{"notice":null,"disabledFeatures":[],"minVersionCode":1,"rollout":100}' >/dev/null
python3 - <<'PY'
import sqlite3
c = sqlite3.connect('/opt/nongda/data/nongda.db')
for t in ('events', 'devices', 'feedback', 'crashes'):
    c.execute('DELETE FROM %s' % t)
try:
    c.execute("DELETE FROM sqlite_sequence")
except Exception:
    pass
c.commit()
c.close()
PY
rm -f /opt/nongda/data/version.json
find /opt/nongda/data/feedback -mindepth 1 -maxdepth 1 -type d -exec rm -rf {} +
chown -R nongda:nongda /opt/nongda/data
echo "== 12 post-cleanup state"
$C "$API/version?v=81&d=test-dev-1" | jget "(d['versionCode'], d['hasUpdate'], d['notice'], d['disabledFeatures'], d['rollout'])"
$C -H "$A" "$API/admin/stats?days=7" | jget "(d['dauToday'], d['usersToday'], d['mau'], d['newDevicesToday'], d['crashes'], d['feedback'])"
$C -H "$A" "$API/admin/config" | jget "(d['notice'], d['disabledFeatures'], d['minVersionCode'], d['rollout'])"
$C -H "$A" "$API/admin/feedback?limit=10" | jget "len(d['items'])"
$C -H "$A" "$API/admin/crashes?limit=10" | jget "len(d['items'])"
$C -H "$A" "$API/admin/users?days=7" | jget "(len(d['items']), len(d['anonymousDevices']))"
echo "-- cleanup db row counts"
python3 -c "import sqlite3;c=sqlite3.connect('/opt/nongda/data/nongda.db');print([ (t,c.execute('select count(*) from '+t).fetchone()[0]) for t in ('events','devices','feedback','crashes')])"
echo "== 13 DSH original endpoint (expect 401)"
curl -sk -o /dev/null -w 'dsh /api/v1/devices HTTP:%{http_code}\n' https://127.0.0.1:443/api/v1/devices
echo "== 14 admin html"
$C -o /dev/null -w 'admin html HTTP:%{http_code} size:%{size_download}\n' "$B/admin"
echo "DONE"
