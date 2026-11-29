#!/usr/bin/env bash
# 心潮念网关 · 一键安装和自检（作者 White-ting）
# 许可：可以自己部署、自己改着用；原样的、改过的都不许转给别人或传到别处，想分享请给仓库地址
#       github.com/White-ting/Aru-kit。不许商用（包括收费帮人搭）。全文见 LICENSE。
#
# 用法（在网关文件夹里跑）：
#   bash setup.sh          一步步问你，装好网关、让它一直开着、开好隧道，最后告诉你 Aru 里填什么
#   bash setup.sh check    只检查、不改东西：哪一步通了、哪一步没通。输出里没有钥匙和口令，可以给帮你的 AI 看
#   bash setup.sh url      看现在的公网地址（临时隧道重开以后地址会变）
#   bash setup.sh key      看 Aru 里 API Key 要填的那一串（只给你自己看，别发给任何人和 AI）
#   bash setup.sh restart  重启网关（改了 .env 以后用）
#
# ⚠️ 别用「经过这个网关说话的 AI」带你跑这个脚本：装服务、重启的时候网关会停几秒，那个 AI 自己的线也会断，
#    你们会一起卡在半路。用不经过网关的 AI（电脑上的 Codex、Qoder、WorkBuddy，或者 Aru 里直连模型的那个供应商）。
#
# 只用系统自带的东西（bash、curl、node）。支持 Linux（systemd）和 Mac（launchd）。

set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV="$DIR/.env"
SVC=xinchao-gateway
TSVC=xinchao-gateway-tunnel
LABEL=local.xinchao-gateway
TLABEL=local.xinchao-gateway-tunnel
OS="$(uname -s)"
LOGDIR="$HOME/Library/Logs"

say()  { printf '%s\n' "$*"; }
ok()   { printf '  ✅ %s\n' "$*"; }
bad()  { printf '  ❌ %s\n' "$*"; }
warn() { printf '  ⚠️  %s\n' "$*"; }
step() { printf '\n—— %s ——\n' "$*"; }
die()  { printf '\n❌ %s\n停在这一步了。照上面说的改好，再跑一次 bash setup.sh。\n' "$*"; exit 1; }
ask()  { local a; read -r -p "$1" a; printf '%s' "$a"; }
confirm() { local a; read -r -p "$1 [y/n] " a; case "$a" in y|Y|yes|是|好) return 0;; *) return 1;; esac; }
mask() { local s="$1"; local n=${#s}; if [ "$n" -le 8 ]; then printf '（%d 位）' "$n"; else printf '%s…%s（%d 位）' "${s:0:4}" "${s:n-4:4}" "$n"; fi; }

# .env 里某一项的值（不打印）
envget() { [ -f "$ENV" ] && grep -E "^$1=" "$ENV" | tail -1 | cut -d= -f2- ; }
port() { local p; p="$(envget PORT)"; printf '%s' "${p:-8790}"; }

sudo_() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi; }

need_tty() {
  if [ ! -t 0 ]; then
    say "这个命令要你自己在终端里跑（它会问你问题，钥匙也要你自己输）。"
    say "帮你的 AI 可以跑 bash setup.sh check 看哪里不通，但别让它替你跑安装。"
    exit 1
  fi
}

node_ok() {
  command -v node >/dev/null 2>&1 || return 1
  node -e 'const [a,b]=process.versions.node.split(".").map(Number);process.exit(a>20||(a===20&&b>=6)?0:1)'
}

healthz() { curl -s --noproxy '*' --max-time 5 "http://127.0.0.1:$(port)/healthz" 2>/dev/null; }

# 用 curl 打一个带钥匙的请求，只拿状态码。钥匙从标准输入给 curl，不出现在命令行里
code_with_key() { # $1=网址 $2=钥匙
  printf 'header = "Authorization: Bearer %s"\n' "$2" | curl -s -K - -o /dev/null -w '%{http_code}' --max-time 15 "$1" 2>/dev/null
}

svc_active() {
  if [ "$OS" = Darwin ]; then launchctl list 2>/dev/null | grep -q "[[:space:]]$1\$"
  else systemctl is-active --quiet "$1" 2>/dev/null; fi
}

tunnel_url() {
  local log=""
  if [ "$OS" = Darwin ]; then log="$(cat "$LOGDIR/xinchao-gateway-tunnel.log" 2>/dev/null)"
  else log="$(journalctl -u "$TSVC" --no-pager -n 400 2>/dev/null || sudo_ journalctl -u "$TSVC" --no-pager -n 400 2>/dev/null)"; fi
  printf '%s' "$log" | grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' | tail -1
}

# ———————————————————— check：只看不改 ————————————————————
cmd_check() {
  say "心潮念网关自检（只看不改；下面没有钥匙和口令）"
  step "1. 电脑"
  say "  系统：$OS"
  if node_ok; then ok "Node $(node -v)"; else bad "没有 Node，或者版本低于 20.6（$(node -v 2>/dev/null || echo 没装)）"; fi
  step "2. 设置文件 .env"
  if [ ! -f "$ENV" ]; then bad "没有 .env：还没跑过 bash setup.sh"; else
    local miss=""
    for k in GATEWAY_KEY UPSTREAM_URL UPSTREAM_KEY XINCHAO_URL XINCHAO_TOKEN; do
      v="$(envget "$k")"
      if [ -z "$v" ] || printf '%s' "$v" | grep -qE '换成|example'; then miss="$miss $k"; fi
    done
    if [ -z "$miss" ]; then ok "五项都填了"; else bad "这几项没填或还是模板里的：$miss"; fi
    perm="$(ls -l "$ENV" | cut -c1-10)"; case "$perm" in -rw-------) ok "只有你能读（600）";; *) warn "权限是 $perm，建议 chmod 600 .env";; esac
    say "  上游地址：$(envget UPSTREAM_URL)"
    say "  心潮地址：$(envget XINCHAO_URL)"
  fi
  step "3. 网关在不在跑"
  if svc_active "$( [ "$OS" = Darwin ] && echo $LABEL || echo $SVC)"; then ok "已经装成服务，开着"; else warn "没装成服务，或者没开着"; fi
  h="$(healthz)"; if [ -n "$h" ]; then ok "本机能连上：$h"; else bad "本机连不上 127.0.0.1:$(port)（网关没开）"; fi
  if [ -f "$ENV" ]; then
    step "4. 心潮念"
    xu="$(envget XINCHAO_URL)"; xu="${xu%/}"
    c="$(code_with_key "$xu/v1/state" "$(envget XINCHAO_TOKEN)")"
    case "$c" in
      000) bad "连不上心潮念（$xu）：心潮念没开，或者地址不对";;
      401) bad "心潮念说口令不对（401）：XINCHAO_TOKEN 要填心潮念 .env 里的 DYNAMIC_MIND_TOKEN，不是桥口令";;
      *)   ok "心潮念通了，口令对（状态码 $c）";;
    esac
    step "5. 上游模型"
    uu="$(envget UPSTREAM_URL)"; uu="${uu%/}"
    c="$(code_with_key "$uu/models" "$(envget UPSTREAM_KEY)")"
    case "$c" in
      200) ok "上游通了，钥匙对";;
      401|403) bad "上游说钥匙不对（$c）：检查 UPSTREAM_KEY";;
      000) bad "连不上上游（$uu）：地址不对，或者这台机器上不了这个网站";;
      *)   warn "上游回了 $c（有的服务商没有模型列表接口，不一定是坏了；在 Aru 里聊一句看日志最准）";;
    esac
  fi
  step "6. 隧道（手机从外面连进来的路）"
  if svc_active "$( [ "$OS" = Darwin ] && echo $TLABEL || echo $TSVC)"; then
    u="$(tunnel_url)"
    if [ -n "$u" ]; then
      ok "临时隧道开着：$u"
      ec="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$u/healthz" 2>/dev/null)"
      [ "$ec" = 200 ] && ok "从外面连得上" || bad "从外面连不上（$ec）：等半分钟再查；还不行就 bash setup.sh restart"
      say "  Aru 里服务地址应该是：$u/v1"
    else warn "隧道服务开着，但还没拿到地址（刚开的话等十几秒）"; fi
  else say "  没装脚本的临时隧道（你自己用域名、反代的，照你自己的检查）"; fi
  step "7. 网关最近的日志（没有聊天内容）"
  if [ "$OS" = Darwin ]; then tail -n 15 "$LOGDIR/xinchao-gateway.log" 2>/dev/null
  else journalctl -u "$SVC" --no-pager -n 15 -o cat 2>/dev/null || sudo_ journalctl -u "$SVC" --no-pager -n 15 -o cat 2>/dev/null; fi
}

# ———————————————————— 装服务 ————————————————————
install_service() {
  local nodebin; nodebin="$(command -v node)"
  if [ "$OS" = Darwin ]; then
    mkdir -p "$HOME/Library/LaunchAgents" "$LOGDIR"
    local pl="$HOME/Library/LaunchAgents/$LABEL.plist"
    cat > "$pl" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$nodebin</string><string>$DIR/gateway.mjs</string></array>
  <key>WorkingDirectory</key><string>$DIR</string>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$LOGDIR/xinchao-gateway.log</string>
  <key>StandardErrorPath</key><string>$LOGDIR/xinchao-gateway.log</string>
</dict>
</plist>
EOF
    launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null
    launchctl bootstrap "gui/$(id -u)" "$pl" || die "launchctl 没装上网关服务"
  else
    command -v systemctl >/dev/null 2>&1 || die "这台机器没有 systemd（有的容器、精简系统没有）。照教程第 6 步手动开，或者用 pm2"
    local unit="/etc/systemd/system/$SVC.service"
    say "  要写 $unit，可能会问你这台机器的登录密码（sudo）。"
    sudo_ tee "$unit" >/dev/null <<EOF
[Unit]
Description=心潮念网关
After=network-online.target

[Service]
WorkingDirectory=$DIR
ExecStart=$nodebin gateway.mjs
Restart=on-failure
RestartSec=10
User=$(id -un)

[Install]
WantedBy=multi-user.target
EOF
    sudo_ systemctl daemon-reload && sudo_ systemctl enable "$SVC" >/dev/null 2>&1 && sudo_ systemctl restart "$SVC" || die "systemd 没把网关开起来：看 sudo journalctl -u $SVC -n 30"
  fi
}

install_tunnel() {
  local cf; cf="$(command -v cloudflared)"
  if [ "$OS" = Darwin ]; then
    local pl="$HOME/Library/LaunchAgents/$TLABEL.plist"
    : > "$LOGDIR/xinchao-gateway-tunnel.log"
    cat > "$pl" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>Label</key><string>$TLABEL</string>
  <key>ProgramArguments</key><array><string>$cf</string><string>tunnel</string><string>--no-autoupdate</string><string>--url</string><string>http://127.0.0.1:$(port)</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$LOGDIR/xinchao-gateway-tunnel.log</string>
  <key>StandardErrorPath</key><string>$LOGDIR/xinchao-gateway-tunnel.log</string>
</dict>
</plist>
EOF
    launchctl bootout "gui/$(id -u)/$TLABEL" 2>/dev/null
    launchctl bootstrap "gui/$(id -u)" "$pl" || die "launchctl 没装上隧道服务"
  else
    sudo_ tee "/etc/systemd/system/$TSVC.service" >/dev/null <<EOF
[Unit]
Description=心潮念网关的临时隧道
After=network-online.target $SVC.service

[Service]
ExecStart=$cf tunnel --no-autoupdate --url http://127.0.0.1:$(port)
Restart=always
RestartSec=10
User=$(id -un)

[Install]
WantedBy=multi-user.target
EOF
    sudo_ systemctl daemon-reload && sudo_ systemctl enable "$TSVC" >/dev/null 2>&1 && sudo_ systemctl restart "$TSVC" || die "systemd 没把隧道开起来：看 sudo journalctl -u $TSVC -n 30"
  fi
}

restart_gw() {
  if [ "$OS" = Darwin ]; then launchctl kickstart -k "gui/$(id -u)/$LABEL" || die "重启失败"
  else sudo_ systemctl restart "$SVC" || die "重启失败"; fi
}

wait_health() { local i; for i in 1 2 3 4 5 6 7 8 9 10; do [ -n "$(healthz)" ] && return 0; sleep 1; done; return 1; }

# 找心潮念 .env 里的 DYNAMIC_MIND_TOKEN（不打印）
find_xc_env() {
  local roots="/opt /root /home /srv /data /usr/local $HOME"; [ "$OS" = Darwin ] && roots="$HOME /opt /usr/local"
  # shellcheck disable=SC2086
  find $roots -maxdepth 5 -name .env -type f 2>/dev/null | while IFS= read -r f; do
    grep -qE '^DYNAMIC_MIND_TOKEN=.+' "$f" 2>/dev/null && printf '%s\n' "$f"
  done | sort -u
}

# ———————————————————— 安装 ————————————————————
cmd_install() {
  need_tty
  cat <<'EOF'
================ 心潮念网关 · 一键安装 ================
它会：检查 Node → 问你几样东西写进 .env → 试心潮念和模型通不通
      → 装成一直开着的服务 → 开一条临时隧道 → 告诉你 Aru 里填什么。
钥匙和口令输入时屏幕上不显示，这是正常的，输完按回车就行。

⚠️ 先确认：你现在是不是在用「经过这个网关说话的 AI」带你做？
   如果是，换一个不经过网关的（电脑上的 Codex、Qoder、WorkBuddy，或者 Aru 里直连模型的供应商）。
   装服务、重启时网关会停几秒，那个 AI 也会跟着断线，你们会一起卡在半路。
EOF
  confirm "确认没在用经过网关的 AI，继续？" || exit 0

  step "第 1 步：检查 Node"
  node_ok || die "需要 Node 20.6 或更新的版本（现在：$(node -v 2>/dev/null || echo 没装)）。桥用的就是 Node，先照适配器教程装好"
  ok "Node $(node -v)"
  [ -f "$DIR/gateway.mjs" ] || die "这个文件夹里没有 gateway.mjs：要在网关文件夹里跑 bash setup.sh"
  [ -w "$DIR" ] || die "你没有这个文件夹的写权限：sudo chown \$USER \"$DIR\""
  ok "网关文件夹：$DIR"
  if [ "$OS" = Darwin ]; then case "$DIR" in /Volumes/*) die "网关放在外置盘上（$DIR），Mac 开机自启的服务读不到外置盘。挪到你的用户文件夹里，比如 ~/xinchao-gateway，再跑";; esac; fi

  local redo=1
  if [ -f "$ENV" ]; then
    step "已经有 .env 了"
    if confirm "保留现在的设置，只装服务和隧道？（选 n 就重新填一遍，旧的会备份）"; then redo=0
    else cp "$ENV" "$ENV.bak-$(date +%Y%m%d%H%M%S)" && ok "旧的备份成 .env.bak-…"; fi
  fi

  if [ "$redo" = 1 ]; then
    step "第 2 步：原来的模型（Aru 里原来填的那家）"
    say "  在 Aru → 模型供应商 里打开你原来那个，看「服务地址」。写到 /v1 为止，比如 https://api.example.com/v1"
    local uu uk
    while :; do
      uu="$(ask '  服务地址：')"; uu="${uu%/}"; uu="${uu%/chat/completions}"
      case "$uu" in http://*|https://*) ;; *) bad "要 http:// 或 https:// 开头"; continue;; esac
      case "$uu" in */v1) break;; *) warn "地址不是 /v1 结尾。大多数服务商要写到 /v1"; confirm "  确定就用这个？" && break;; esac
    done
    while :; do
      read -r -s -p "  这家的 API Key（输入时不显示）：" uk; say ""
      [ ${#uk} -ge 8 ] && break; bad "太短了，再粘一次"
    done
    say "  收到：$(mask "$uk")"
    local c; c="$(code_with_key "$uu/models" "$uk")"
    case "$c" in
      200) ok "试过了，地址和钥匙都对";;
      401|403) bad "服务商说钥匙不对（$c）"; confirm "  还是继续？（n 就退出重来）" || exit 1;;
      000) bad "连不上 $uu：地址不对，或者这台机器上不了这个网站"; confirm "  还是继续？" || exit 1;;
      *) warn "服务商回了 $c（有的没有模型列表接口，不一定是坏了），先继续";;
    esac

    step "第 3 步：心潮念"
    local xu xt=""
    xu="$(ask '  心潮念的地址（跟心潮念在同一台机器就直接回车，用 http://127.0.0.1:18110）：')"; xu="${xu:-http://127.0.0.1:18110}"; xu="${xu%/}"
    say "  正在找心潮念的 .env（里面的 DYNAMIC_MIND_TOKEN 就是网关要的口令）……"
    local list n f
    list="$(find_xc_env)"; n="$(printf '%s' "$list" | grep -c . )"
    if [ "$n" = 1 ]; then f="$list"; say "  找到了：$f"; confirm "  用这个？" || f=""
    elif [ "$n" -gt 1 ]; then
      say "  找到几个："; printf '%s\n' "$list" | nl -w4 -s'. '
      local i; i="$(ask '  心潮念的是第几个？（都不是就直接回车）')"
      [ -n "$i" ] && f="$(printf '%s\n' "$list" | sed -n "${i}p")"
    else f=""; fi
    if [ -n "${f:-}" ]; then xt="$(grep -E '^DYNAMIC_MIND_TOKEN=' "$f" | tail -1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//' -e "s/^'//" -e "s/'\$//")"; fi
    if [ -z "$xt" ]; then
      say "  那就手动填：去心潮念文件夹的 .env 里找 DYNAMIC_MIND_TOKEN= 那一行，复制等号后面的。"
      say "  （不是桥口令 BRIDGE_MACHINE_TOKEN，两串长得像，但管的不是一回事）"
      read -r -s -p "  DYNAMIC_MIND_TOKEN（输入时不显示）：" xt; say ""
    fi
    say "  口令：$(mask "$xt")"
    c="$(code_with_key "$xu/v1/state" "$xt")"
    case "$c" in
      000) bad "连不上心潮念（$xu）。心潮念开着吗？"; confirm "  还是继续？" || exit 1;;
      401) die "心潮念说口令不对（401）。要的是心潮念 .env 里的 DYNAMIC_MIND_TOKEN";;
      *) ok "心潮念通了，口令对";;
    esac

    step "第 4 步：写 .env"
    local gk; gk="$(node -e 'console.log(require("crypto").randomBytes(24).toString("hex"))')"
    GK="$gk" UU="$uu" UK="$uk" XU="$xu" XT="$xt" SRC="$DIR/.env.example" DST="$ENV" node -e '
      const fs=require("fs"); const v={GATEWAY_KEY:process.env.GK,UPSTREAM_URL:process.env.UU,UPSTREAM_KEY:process.env.UK,XINCHAO_URL:process.env.XU,XINCHAO_TOKEN:process.env.XT};
      const seen=new Set(); let out=fs.readFileSync(process.env.SRC,"utf8").split("\n").map(l=>{const m=l.match(/^([A-Z_]+)=/); if(m&&v[m[1]]!==undefined&&!seen.has(m[1])){seen.add(m[1]);return m[1]+"="+v[m[1]];} return l;});
      for(const k of Object.keys(v)) if(!seen.has(k)) out.push(k+"="+v[k]);
      fs.writeFileSync(process.env.DST,out.join("\n"),{mode:0o600}); fs.chmodSync(process.env.DST,0o600);' || die "写 .env 失败"
    ok "写好了，只有你能读（600）。网关口令是新生成的，最后会告诉你怎么看"
  fi

  step "第 5 步：让网关一直开着（开机也会自己起来）"
  if [ -n "$(healthz)" ] && ! svc_active "$( [ "$OS" = Darwin ] && echo $LABEL || echo $SVC)"; then
    warn "已经有一个网关在 $(port) 端口跑着（多半是之前手动 node gateway.mjs 开的）"
    say "  要先把它停掉：在开着它的那个窗口按 Ctrl+C；窗口找不到了就跑：pkill -f \"node gateway.mjs\""
    confirm "  停好了？" || exit 1
  fi
  say "  ⚠️ 接下来网关会停几秒再开。经过网关说话的 AI 这时会断线（见开头）。"
  install_service
  wait_health || die "网关没开起来。跑 bash setup.sh check 看是哪一项"
  ok "网关开着：$(healthz)"

  step "第 6 步：公网地址（手机从外面连进来）"
  say "  1) 用 cloudflared 临时隧道（最简单，马上能用；但隧道重开地址会变，变了要回 Aru 改）"
  say "  2) 我自己有域名、反代或固定隧道（跳过这一步，地址自己弄，要 https://）"
  local t; t="$(ask '  选 1 或 2：')"
  local url=""
  if [ "$t" = 1 ]; then
    if ! command -v cloudflared >/dev/null 2>&1; then
      bad "没装 cloudflared。照适配器教程第 2 步装好，再跑一次 bash setup.sh（选保留设置）"
    else
      install_tunnel
      say "  等隧道拿到地址（十几秒）……"
      local i; for i in $(seq 1 30); do url="$(tunnel_url)"; [ -n "$url" ] && break; sleep 1; done
      if [ -z "$url" ]; then bad "半分钟还没拿到地址。等一会儿跑 bash setup.sh url"
      else
        ok "地址：$url"
        for i in $(seq 1 20); do [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$url/healthz")" = 200 ] && break; sleep 2; done
        [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$url/healthz")" = 200 ] && ok "从外面连得上" || warn "外面暂时还连不上，过一两分钟用手机浏览器打开 $url/healthz 看看"
      fi
    fi
  fi

  local show="${url:-https://你的地址}"
  cat <<EOF

================ 装好了 ================
接下来在手机上做（Aru → 总设置 → 模型供应商 → API 与供应商）：
  1. 新建一个供应商（原来那个留着，网关出问题时能切回去）
  2. 服务地址：$show/v1
  3. API Key：网关口令。在这个窗口跑  bash setup.sh key  看（只给你自己看，别截图、别发给 AI）
  4. 高级设置 → 协议选「OpenAI 兼容」，别的用默认
  5. 点测试连接，再把聊天用的模型换到这个新供应商下面

以后用得上的：
  bash setup.sh check    哪里不通（输出可以给帮你的 AI 看）
  bash setup.sh url      临时隧道重开以后，看新地址
  bash setup.sh restart  改了 .env 以后重启
EOF
}

case "${1:-install}" in
  install) cmd_install ;;
  check)   cmd_check ;;
  url)     u="$(tunnel_url)"; if [ -n "$u" ]; then say "$u"; say "Aru 里服务地址填：$u/v1"; else say "没找到临时隧道的地址（没装，或者刚开还没拿到）"; fi ;;
  key)     need_tty; say "Aru 里 API Key 填下面这一串（只给你自己看，别截图、别发给任何人和 AI）："; say "$(envget GATEWAY_KEY)" ;;
  restart) say "⚠️ 网关会停几秒，经过网关说话的 AI 会断线。"; restart_gw; wait_health && say "✅ 重启好了：$(healthz)" || say "❌ 没起来，跑 bash setup.sh check" ;;
  *) sed -n '2,15p' "$0" ;;
esac
