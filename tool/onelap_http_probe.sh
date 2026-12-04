#!/usr/bin/env bash
# OneLap / OTM 鉴权链路只读探针（不写任何数据，不打印密码/token 明文）
#
# 用法：
#   ./tool/onelap_http_probe.sh --config <App 导出的配置.json>
#   ./tool/onelap_http_probe.sh --creds <只含账号密码的 json>
#   ./tool/onelap_http_probe.sh --username 账号 --password 密码
#   ONELAP_USERNAME=账号 ONELAP_PASSWORD=密码 ./tool/onelap_http_probe.sh
#   ONELAP_TOKEN=<otm 网页 localStorage 里的 token> [ONELAP_COOKIE=...] ./tool/onelap_http_probe.sh
#
# 它要回答的问题：ride_record/list 返回 403 "Authorization fail!" 时，到底是
#   (a) token 签发方变了（www 签发的 token 不再被 otm 认可），
#   (b) 现在还需要登录时下发的 onelap_web_session cookie，
#   (c) 接口本身换了写法。
set -u

UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
WWW='https://www.onelap.cn'
OTM='https://otm.onelap.cn'
U='https://u.onelap.cn'
DAYS="${DAYS:-7}"
END=$(date +%F)
START=$(date -v-"${DAYS}"d +%F 2>/dev/null || date -d "-${DAYS} days" +%F)

USERNAME="${ONELAP_USERNAME:-}"
PASSWORD="${ONELAP_PASSWORD:-}"
while [ $# -gt 0 ]; do
  case "$1" in
    --config)   # App「设置 → 导出配置」的 JSON（只取 settings.onelap.*）
                USERNAME="$(jq -r '.settings.onelap.username // empty' "$2")"
                PASSWORD="$(jq -r '.settings.onelap.password // empty' "$2")"; shift 2;;
    --creds)    # 简单凭据文件：{"username":"...","password":"..."}
                USERNAME="$(jq -r '.username // .account // empty' "$2")"
                PASSWORD="$(jq -r '.password // empty' "$2")"; shift 2;;
    --username) USERNAME="$2"; shift 2;;
    --password) PASSWORD="$2"; shift 2;;
    *) echo "未知参数: $1"; exit 2;;
  esac
done
# 也可以完全不登录，直接喂浏览器里抄来的 token / cookie 做对照。
EXTERNAL_TOKEN="${ONELAP_TOKEN:-}"
EXTERNAL_COOKIE="${ONELAP_COOKIE:-}"
if [ -z "$EXTERNAL_TOKEN" ] && { [ -z "$USERNAME" ] || [ -z "$PASSWORD" ]; }; then
  echo "缺少凭据：需要 --config、ONELAP_USERNAME/ONELAP_PASSWORD，或 ONELAP_TOKEN[/ONELAP_COOKIE]"
  exit 2
fi

mask() { local v="$1"; [ -z "$v" ] && { printf '<空>'; return; }; printf '%s…(%d字符)' "${v:0:6}" "${#v}"; }
jq_() { jq -r "$1 // empty" 2>/dev/null; }
line() { printf -- '-- %-40s HTTP %-4s %s\n' "$1" "$2" "$3"; }

# 一次请求：$1=token(或-) $2=cookie(或-) $3=method $4=url $5=body
req() {
  local tk="$1" ck="$2" method="$3" url="$4" body="${5:-}" hdr tmp code
  hdr=$(mktemp); tmp=$(mktemp)
  local args=(-sS -m 30 -A "$UA" -D "$hdr" -o "$tmp" -w '%{http_code}' -X "$method")
  [ "$tk" != "-" ] && args+=(-H "Authorization: $tk")
  [ "$ck" != "-" ] && args+=(-H "Cookie: $ck")
  [ -n "$body" ] && args+=(-H 'Content-Type: application/json' --data "$body")
  code=$(curl "${args[@]}" "$url")
  LAST_CODE="$code"
  # 解析必须用完整响应体；截断只发生在展示层。
  LAST_FULL="$(cat "$tmp")"
  LAST_BODY="$(head -c 300 "$tmp" | tr -d '\n')"
  LAST_SETCOOKIE="$(grep -i '^set-cookie:' "$hdr" | sed 's/^[Ss]et-[Cc]ookie: //' | tr -d '\r' | paste -sd'; ' -)"
  rm -f "$hdr" "$tmp"
}
report() { line "$1" "$LAST_CODE" "$LAST_BODY"; }

echo "窗口: $START ~ $END"; echo

if [ -n "$EXTERNAL_TOKEN" ]; then
  echo "=== 0. 直接使用外部提供的 token（来自浏览器 localStorage）==="
  WWW_TK="$EXTERNAL_TOKEN"; WWW_CK="${EXTERNAL_COOKIE:-}"; OTM_TK="$EXTERNAL_TOKEN"; OTM_CK="${EXTERNAL_COOKIE:-}"; U_TK=""
  echo "token=$(mask "$EXTERNAL_TOKEN")  cookie=$(mask "${EXTERNAL_COOKIE:-}")"
  echo
fi

echo "=== 1. 在两个域名上分别登录，看各自签发什么 ==="
if [ -z "$EXTERNAL_TOKEN" ]; then
HASH=$(printf '%s' "$PASSWORD" | md5 | cut -d' ' -f1)
BODY=$(jq -nc --arg a "$USERNAME" --arg p "$HASH" '{account:$a,password:$p}')
for HOST in "$WWW" "$OTM" "$U"; do
  echo "[$HOST/api/login]"
  req - - POST "$HOST/api/login" "$BODY"
  echo "   HTTP $LAST_CODE"
  echo "   body: $(printf '%s' "$LAST_BODY" | head -c 200)"
  echo "   set-cookie: $(mask "$LAST_SETCOOKIE")"
  R="$LAST_FULL"
  TK=$(printf '%s' "$R" | jq -r 'if (.data|type)=="array" then .data[0].token else .data.token end // empty' 2>/dev/null)
  RT=$(printf '%s' "$R" | jq -r 'if (.data|type)=="array" then .data[0].refresh_token else .data.refresh_token end // empty' 2>/dev/null)
  UID_=$(printf '%s' "$R" | jq -r 'if (.data|type)=="array" then .data[0].userinfo.uid else .data.userinfo.uid end // empty' 2>/dev/null)
  echo "   token=$(mask "$TK") refresh=$(mask "$RT") uid=${UID_:-<未取到>}"
  case "$HOST" in
    "$WWW") WWW_TK="$TK"; WWW_RT="$RT"; WWW_CK="$LAST_SETCOOKIE";;
    "$OTM") OTM_TK="$TK"; OTM_RT="$RT"; OTM_CK="$LAST_SETCOOKIE";;
    "$U")   U_TK="$TK";; 
  esac
  [ -z "${UID_:-}" ] || OL_UID="$UID_"
  echo
done
fi

LIST_BODY=$(jq -nc --arg s "$START" --arg e "$END" '{page:1,limit:5,start_date:$s,end_date:$e}')
CAP_BODY=$(jq -nc --arg u "${OL_UID:-}" '{uid:$u}')

echo "=== 2. 逐个组合打 ride_record/list（otm 域）==="
for combo in "www-token|${WWW_TK:-}|-" "otm-token|${OTM_TK:-}|-" \
             "u-token|${U_TK:-}|-" "www-token+www-cookie|${WWW_TK:-}|${WWW_CK:-}" \
             "otm-token+otm-cookie|${OTM_TK:-}|${OTM_CK:-}" \
             "www-cookie-only|-|${WWW_CK:-}" "no-auth|-|-"; do
  name=${combo%%|*}; rest=${combo#*|}; tk=${rest%%|*}; ck=${rest#*|}
  [ -z "$tk" ] && tk="-"
  [ -z "$ck" ] && ck="-"
  req "$tk" "$ck" POST "$OTM/api/otm/ride_record/list" "$LIST_BODY"
  report "list @otm  [$name]"
done
echo

echo "=== 3. 同样的 token 打 capability_list（预导入）==="
for combo in "www-token|${WWW_TK:-}|-" "otm-token|${OTM_TK:-}|-" "www-token+www-cookie|${WWW_TK:-}|${WWW_CK:-}"; do
  name=${combo%%|*}; rest=${combo#*|}; tk=${rest%%|*}; ck=${rest#*|}
  [ -z "$tk" ] && tk="-"; [ -z "$ck" ] && ck="-"
  req "$tk" "$ck" POST "$OTM/api/otm/ride_record/capability_list" "$CAP_BODY"
  report "capability_list [$name]"
done
echo

echo "=== 4. token 校验端点 /api/userinfo（GET）==="
for combo in "www-token|${WWW_TK:-}|-" "otm-token|${OTM_TK:-}|-"; do
  name=${combo%%|*}; rest=${combo#*|}; tk=${rest%%|*}; ck=${rest#*|}
  [ -z "$tk" ] && tk="-"; [ -z "$ck" ] && ck="-"
  req "$tk" "$ck" GET "$OTM/api/userinfo"
  report "userinfo [$name]"
done
echo

echo "=== 5. 刷新链路 ==="
[ -n "${WWW_RT:-}" ] && { req - - POST "$WWW/api/token" "$(jq -nc --arg t "$WWW_RT" '{token:$t,from:"web",to:"web"}')"; report "www /api/token"; }
[ -n "${OTM_RT:-}" ] && { req - - POST "$OTM/api/token" "$(jq -nc --arg t "$OTM_RT" '{token:$t,from:"web",to:"web"}')"; report "otm /api/token"; }
echo

echo "=== 6. 如果某次 list 成功，顺手确认详情/FIT 端点是否也通 ==="
req "${WWW_TK:-${OTM_TK:-}}" "${WWW_CK:-}" POST "$OTM/api/otm/ride_record/list" "$LIST_BODY"
ID=$(printf '%s' "$LAST_FULL" | jq -r '(.data.list // [])[0].id // empty' 2>/dev/null)
if [ -n "$ID" ]; then
  echo "取到记录 id=$ID"
  req "${WWW_TK:-}" "${WWW_CK:-}" GET "$OTM/api/otm/ride_record/analysis/$ID"
  report "analysis/$ID"
  req "${WWW_TK:-}" "${WWW_CK:-}" GET "$OTM/api/otm/ride_record/analysis/fit_content/$ID"
  report "fit_content/$ID"
else
  echo "列表未取到 id，跳过"
fi
