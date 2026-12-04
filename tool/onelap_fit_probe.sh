#!/usr/bin/env bash
# 用 otm 域登录拿到的新 token，端到端验证 FIT 下载链路（只读，只写 /tmp）
#
#   ./tool/onelap_fit_probe.sh --creds .onelap_creds.json
#
# 依次尝试 App 代码里存在的每一条下载路径：
#   1. GET /api/otm/ride_record/analysis/{id}          取详情里的 fit 字段
#   2. GET /api/otm/ride_record/analysis/fit_content/{id}
#   3. GET /api/otm/ride_record/analysis/fit_content/{base64(fileKey)}
#   4. GET 详情里的 fit_url / fitUrl / durl 直链
# 并校验每个结果是不是真的 FIT（偏移 8 处为 ".FIT"）。
set -u

UA='Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36'
OTM='https://otm.onelap.cn'
U='https://u.onelap.cn'
OUT=/tmp/onelap_fit_probe
DAYS="${DAYS:-7}"

USERNAME=""; PASSWORD=""
while [ $# -gt 0 ]; do
  case "$1" in
    --creds)    USERNAME="$(jq -r '.username // .account // empty' "$2")"
                PASSWORD="$(jq -r '.password // empty' "$2")"; shift 2;;
    --config)   USERNAME="$(jq -r '.settings.onelap.username // empty' "$2")"
                PASSWORD="$(jq -r '.settings.onelap.password // empty' "$2")"; shift 2;;
    *) echo "未知参数: $1"; exit 2;;
  esac
done
[ -z "$USERNAME" ] || [ -z "$PASSWORD" ] && { echo "需要 --creds 或 --config"; exit 2; }

mask() { local v="$1"; [ -z "$v" ] && { printf '<空>'; return; }; printf '%s…(%d字符)' "${v:0:6}" "${#v}"; }
mkdir -p "$OUT" && rm -f "$OUT"/*
END=$(date +%F); START=$(date -v-"${DAYS}"d +%F 2>/dev/null || date -d "-${DAYS} days" +%F)

echo "=== 1. otm 登录 ==="
HASH=$(printf '%s' "$PASSWORD" | md5 | cut -d' ' -f1)
LOGIN=$(curl -sS -m 30 -A "$UA" -H 'Content-Type: application/json' -X POST "$OTM/api/login" \
  --data "$(jq -nc --arg a "$USERNAME" --arg p "$HASH" '{account:$a,password:$p}')")
TOKEN=$(printf '%s' "$LOGIN" | jq -r '.data[0].token // empty')
OL_UID=$(printf '%s' "$LOGIN" | jq -r '.data[0].userinfo.uid // empty')
echo "code=$(printf '%s' "$LOGIN" | jq -r '.code') uid=${OL_UID:-?} token=$(mask "$TOKEN")"
[ -z "$TOKEN" ] && { echo "登录失败，终止"; exit 1; }

echo
echo "=== 2. 预导入 + 拉列表（${START} ~ ${END}）==="
curl -sS -m 60 -A "$UA" -H "Authorization: $TOKEN" -H 'Content-Type: application/json' \
  -X POST "$OTM/api/otm/ride_record/capability_list" --data "$(jq -nc --arg u "$OL_UID" '{uid:$u}')" \
  | jq -c '{code,sync:.data.sync}' 2>/dev/null | head -c 300; echo

LIST=$(curl -sS -m 60 -A "$UA" -H "Authorization: $TOKEN" -H 'Content-Type: application/json' \
  -X POST "$OTM/api/otm/ride_record/list" \
  --data "$(jq -nc --arg s "$START" --arg e "$END" '{page:1,limit:5,start_date:$s,end_date:$e}')")
echo "list code=$(printf '%s' "$LIST" | jq -r '.code') 条数=$(printf '%s' "$LIST" | jq -r '.data.list|length' 2>/dev/null)"
echo "--- 列表项里的 fit 相关字段（看接口到底给了什么）---"
printf '%s' "$LIST" | jq -r '.data.list[0] | with_entries(select(.key|test("fit|url|file|key|durl|id|name|start";"i")))' 2>/dev/null | head -30

ID=$(printf '%s' "$LIST" | jq -r '.data.list[0].id // empty')
[ -z "$ID" ] && { echo "列表为空，无法继续"; exit 1; }
echo "选用记录 id=$ID"

echo
echo "=== 3. 详情 /analysis/$ID ==="
DET=$(curl -sS -m 30 -A "$UA" -H "Authorization: $TOKEN" "$OTM/api/otm/ride_record/analysis/$ID")
echo "code=$(printf '%s' "$DET" | jq -r '.code // "-"')"
echo "--- 详情里的 fit 相关字段 ---"
printf '%s' "$DET" | jq -r '(.data.ridingRecord // .data // {}) | with_entries(select(.key|test("fit|url|file|key|durl|distance|time";"i")))' 2>/dev/null | head -30
FILEKEY=$(printf '%s' "$DET" | jq -r '(.data.ridingRecord // .data // {}) | .fileKey // .file_key // empty' 2>/dev/null)
FITURL=$(printf '%s' "$DET" | jq -r '(.data.ridingRecord // .data // {}) | .fit_url // empty' 2>/dev/null)
FITURL2=$(printf '%s' "$DET" | jq -r '(.data.ridingRecord // .data // {}) | .fitUrl // empty' 2>/dev/null)
DURL=$(printf '%s' "$DET" | jq -r '(.data.ridingRecord // .data // {}) | .durl // empty' 2>/dev/null)
echo "fileKey=$(mask "$FILEKEY")"
echo "fit_url=$(mask "$FITURL")"
echo "fitUrl=$(mask "$FITURL2")"
echo "durl=$(mask "$DURL")"

check_fit() { # $1=文件 $2=标签
  local f="$1" label="$2" size magic
  if [ ! -s "$f" ]; then printf -- '  -- %-46s 空/失败\n' "$label"; return 1; fi
  size=$(wc -c < "$f" | tr -d ' ')
  magic=$(python3 - "$f" <<'PY'
import sys
d=open(sys.argv[1],'rb').read(14)
print(d[8:12].decode('latin1') if len(d)>=12 else '<短>')
PY
)
  if [ "$magic" = ".FIT" ]; then
    printf -- '  OK %-46s %8s 字节  magic=%s\n' "$label" "$size" "$magic"; return 0
  fi
  printf -- '  -- %-46s %8s 字节  magic=%s  首行=%s\n' "$label" "$size" "$magic" \
    "$(head -c 80 "$f" | tr -d '\n' | tr -c '[:print:]' '.')"
  return 1
}

echo
echo "=== 4. fit_content 三条路径 ==="
F1="$OUT/fit_by_id.fit"
code=$(curl -sS -m 120 -A "$UA" -H "Authorization: $TOKEN" -o "$F1" -w '%{http_code}' \
  "$OTM/api/otm/ride_record/analysis/fit_content/$ID")
if check_fit "$F1" "fit_content/{id}  [HTTP $code]"; then echo "     ^^^ 这条通路可用"; fi

if [ -n "$FILEKEY" ]; then
  B64=$(printf '%s' "$FILEKEY" | base64 | tr -d '\n')
  F2="$OUT/fit_by_filekey.fit"
  code=$(curl -sS -m 120 -A "$UA" -H "Authorization: $TOKEN" -o "$F2" -w '%{http_code}' \
    "$OTM/api/otm/ride_record/analysis/fit_content/$B64")
  check_fit "$F2" "fit_content/{base64(fileKey)}  [HTTP $code]"
fi

if [ -z "$FILEKEY" ] && [ -n "$FITURL" ]; then
  KEY=$(printf '%s' "$FITURL" | sed 's#^.*/##')
  for cand in "$FITURL" "geo/$KEY" "$KEY"; do
    B64=$(printf '%s' "$cand" | base64 | tr -d '\n')
    F3="$OUT/fit_by_fiturl.fit"
    code=$(curl -sS -m 120 -A "$UA" -H "Authorization: $TOKEN" -o "$F3" -w '%{http_code}' \
      "$OTM/api/otm/ride_record/analysis/fit_content/$B64")
    check_fit "$F3" "fit_content/{base64($cand)}  [HTTP $code]"
  done
fi

echo
echo "=== 5. 直链下载（fit_url / fitUrl / durl）==="
for pair in "fit_url|${FITURL:-}" "fitUrl|${FITURL2:-}" "durl|${DURL:-}"; do
  name=${pair%%|*}; url=${pair#*|}
  [ -z "$url" ] && continue
  case "$url" in http*) full="$url";; *) full="$U/${url#/}";; esac
  f="$OUT/dl_$name.bin"
  code=$(curl -sS -m 120 -A "$UA" -H "Authorization: $TOKEN" -o "$f" -w '%{http_code}' "$full")
  check_fit "$f" "$name 直链 [HTTP $code]"
  echo "     url=$(mask "$full")"
done

echo
echo "结果文件在 $OUT/（可手动检查）"
