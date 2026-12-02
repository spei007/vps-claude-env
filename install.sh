#!/usr/bin/env bash
# vps-claude-env: install Claude Code + document toolchain on a fresh Ubuntu/Debian VPS.
# Usage:
#   sudo ./install.sh              # run every module in order
#   sudo ./install.sh fonts mounts # run selected modules only
#   ./install.sh check             # verify, change nothing
#   ./install.sh list              # list modules
# Safe to re-run: every module checks before it changes anything.
set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="${CONFIG:-$REPO_DIR/config.env}"
export DEBIAN_FRONTEND=noninteractive

c_ok=$'\033[32m'; c_warn=$'\033[33m'; c_err=$'\033[31m'; c_h=$'\033[1;36m'; c_0=$'\033[0m'
log()  { echo "${c_h}==>${c_0} $*"; }
ok()   { echo "  ${c_ok}✓${c_0} $*"; }
warn() { echo "  ${c_warn}!${c_0} $*"; WARNINGS+=("$*"); }
err()  { echo "  ${c_err}✗${c_0} $*"; FAILED+=("$*"); }
have() { command -v "$1" >/dev/null 2>&1; }
WARNINGS=(); FAILED=(); TODO=()
todo() { TODO+=("$*"); }

# ---------- config ----------
if [[ ! -f "$CONFIG" ]]; then
  echo "没有找到 $CONFIG"
  echo "请先执行：cp $REPO_DIR/config.example.env $REPO_DIR/config.env 并按需修改"
  exit 1
fi
REMOTE_HOSTS=(); MOUNTS=(); WIN_FONTS=()
# shellcheck source=/dev/null
source "$CONFIG"
: "${GITHUB_SSH_KEY:=$HOME/.ssh/id_github}"
: "${NO_PROXY_LIST:=localhost,127.0.0.1,100.64.0.0/10}"
: "${NODE_MAJOR:=26}"

need_root() {
  if [[ $EUID -ne 0 ]]; then echo "请用 root 运行（sudo -i 后执行，或 sudo ./install.sh）"; exit 1; fi
}

apt_install() {
  local missing=()
  for p in "$@"; do dpkg -s "$p" >/dev/null 2>&1 || missing+=("$p"); done
  [[ ${#missing[@]} -eq 0 ]] && return 0
  apt-get install -y --no-install-recommends "${missing[@]}"
}

# Replace a marked block in a file (idempotent).
put_block() { # file marker content
  local f="$1" m="$2" content="$3"
  touch "$f"
  sed -i "/# >>> $m >>>/,/# <<< $m <<</d" "$f"
  printf '# >>> %s >>>\n%s\n# <<< %s <<<\n' "$m" "$content" "$m" >> "$f"
}

host_field() { # "alias|addr|user|os" index
  echo "$1" | cut -d'|' -f"$2"
}

# ================= modules =================

mod_proxy() {
  log "代理"
  if [[ -z "${PROXY_URL:-}" ]]; then
    rm -f /etc/profile.d/proxy.sh
    ok "未配置代理（PROXY_URL 为空）"; return
  fi
  cat > /etc/profile.d/proxy.sh <<EOF
export http_proxy="$PROXY_URL"
export https_proxy="$PROXY_URL"
export all_proxy="$PROXY_URL"
export no_proxy="$NO_PROXY_LIST"
EOF
  chmod 600 /etc/profile.d/proxy.sh
  cat > /etc/apt/apt.conf.d/95proxy <<EOF
Acquire::http::Proxy "$PROXY_URL";
Acquire::https::Proxy "$PROXY_URL";
EOF
  export http_proxy="$PROXY_URL" https_proxy="$PROXY_URL" all_proxy="$PROXY_URL" no_proxy="$NO_PROXY_LIST"
  ok "已写入 /etc/profile.d/proxy.sh 与 apt 代理"
}

mod_base() {
  log "基础工具"
  apt-get update -y >/dev/null
  apt_install ca-certificates curl wget gnupg git gh jq ripgrep unzip zip vim tmux screen mosh htop \
    sshfs openssh-client build-essential locales fontconfig \
    && ok "基础包已安装" || err "基础包安装失败"
  locale-gen en_US.UTF-8 zh_CN.UTF-8 >/dev/null 2>&1 && ok "locale: en_US.UTF-8 / zh_CN.UTF-8"
}

mod_swap() {
  log "交换空间"
  if [[ -z "${SWAP_SIZE:-}" ]]; then ok "未配置 SWAP_SIZE，跳过"; return; fi
  if [[ -n "$(swapon --show --noheadings)" ]]; then ok "已有 swap：$(swapon --show --noheadings | awk '{print $1, $3}')"; return; fi
  local mem_mb; mem_mb=$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)
  if (( mem_mb >= 4096 )); then ok "内存 ${mem_mb}MB，无需 swap"; return; fi
  fallocate -l "$SWAP_SIZE" /swapfile && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile \
    && { grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab; ok "已创建 $SWAP_SIZE /swapfile"; } \
    || err "创建 swap 失败"
}

mod_node() {
  log "Node.js ${NODE_MAJOR}"
  if have node && [[ "$(node -v | sed 's/^v//; s/\..*//')" == "$NODE_MAJOR" ]]; then
    ok "node $(node -v) 已安装"
  else
    curl -fsSL "https://deb.nodesource.com/setup_${NODE_MAJOR}.x" | bash - >/dev/null \
      && apt-get install -y nodejs >/dev/null && ok "node $(node -v)" || { err "Node 安装失败"; return; }
  fi
  [[ -n "${NPM_REGISTRY:-}" ]] && npm config set registry "$NPM_REGISTRY" -g >/dev/null && ok "npm registry: $NPM_REGISTRY"
}

mod_claude() {
  log "Claude Code"
  have npm || { err "缺少 npm，先运行 node 模块"; return; }
  if have claude; then
    ok "claude $(claude --version 2>/dev/null | head -1) 已安装（自动更新）"
  else
    npm install -g @anthropic-ai/claude-code >/dev/null 2>&1 && ok "claude $(claude --version | head -1)" || { err "Claude Code 安装失败"; return; }
  fi
  mkdir -p "$HOME/.claude"
  local s="$HOME/.claude/settings.json"
  [[ -f "$s" ]] || echo '{}' > "$s"
  local tmp; tmp=$(mktemp)
  jq --arg m "${CLAUDE_MODEL:-opus}" '.model = $m' "$s" > "$tmp" && mv "$tmp" "$s"
  if [[ "${ENABLE_STATUSLINE:-1}" == "1" ]]; then
    install -m 755 "$REPO_DIR/dotfiles/statusline.sh" "$HOME/.claude/statusline.sh"
    jq --arg c "bash $HOME/.claude/statusline.sh" '.statusLine = {type:"command", command:$c, padding:0}' "$s" > "$tmp" && mv "$tmp" "$s"
    ok "状态栏已启用"
  fi
  ok "settings.json: model=${CLAUDE_MODEL:-opus}"
  # make this repo available as a Claude Code skill
  mkdir -p "$HOME/.claude/skills"
  ln -sfn "$REPO_DIR" "$HOME/.claude/skills/vps-claude-env" && ok "技能已链接到 ~/.claude/skills/vps-claude-env"
  if [[ ! -f "$HOME/.claude/.credentials.json" ]]; then
    todo "运行 claude 并按提示登录你的 Claude 账号（订阅账号用 /login）"
  fi
}

mod_python() {
  log "Python 文档库"
  apt_install python3 python3-pip python3-venv python3-lxml python3-openpyxl python3-defusedxml python3-pil \
    && ok "apt 包已安装" || err "Python apt 包安装失败"
  if [[ -n "${PIP_INDEX_URL:-}" ]]; then
    printf '[global]\nindex-url = %s\n' "$PIP_INDEX_URL" > /etc/pip.conf && ok "pip 源: $PIP_INDEX_URL"
  fi
  local pkgs=(python-docx pymupdf)
  local miss=()
  for p in "${pkgs[@]}"; do python3 -c "import importlib.metadata as m; m.version('$p')" 2>/dev/null || miss+=("$p"); done
  if [[ ${#miss[@]} -gt 0 ]]; then
    pip3 install --break-system-packages -q "${miss[@]}" && ok "pip: ${miss[*]}" || err "pip 安装失败：${miss[*]}"
  else ok "python-docx、pymupdf 已安装"; fi
}

mod_office() {
  log "LibreOffice / PDF / 图片工具"
  apt_install libreoffice-writer libreoffice-calc libreoffice-impress poppler-utils imagemagick qpdf \
    && ok "已安装（soffice / pdftotext / pdftoppm / convert）" || err "Office 工具安装失败"
}

mod_fonts_open() {
  log "开源中文字体 + 微软英文字体"
  apt_install fonts-noto-cjk fonts-noto-cjk-extra fonts-wqy-zenhei fonts-arphic-ukai && ok "Noto CJK / 文泉驿 / AR PL 已安装" || err "中文字体安装失败"
  echo "ttf-mscorefonts-installer msttcorefonts/accepted-mscorefonts-eula select true" | debconf-set-selections
  apt_install ttf-mscorefonts-installer && ok "Times New Roman / Arial 等已安装" || warn "ttf-mscorefonts-installer 失败（从 sourceforge 下载，可重试）"
  mkdir -p "$HOME/.config/fontconfig"
  install -m 644 "$REPO_DIR/dotfiles/fonts.conf" "$HOME/.config/fontconfig/fonts.conf"
  fc-cache -f >/dev/null && ok "字体别名（仿宋_GB2312、方正小标宋等）已配置"
}

mod_tailscale() {
  log "Tailscale"
  if ! have tailscale; then
    curl -fsSL https://tailscale.com/install.sh | sh >/dev/null 2>&1 && ok "已安装" || { err "Tailscale 安装失败"; return; }
  fi
  systemctl enable --now tailscaled >/dev/null 2>&1
  if tailscale status >/dev/null 2>&1; then
    ok "已登录：$(tailscale ip -4 2>/dev/null | head -1)"; return
  fi
  local args=(--ssh=false)
  [[ -n "${TAILSCALE_HOSTNAME:-}" ]] && args+=(--hostname="$TAILSCALE_HOSTNAME")
  if [[ -n "${TAILSCALE_AUTHKEY:-}" ]]; then
    tailscale up --authkey="$TAILSCALE_AUTHKEY" "${args[@]}" && ok "已登录" || err "tailscale up 失败"
  else
    echo "  请在浏览器打开下面出现的链接，用你的 Tailscale 账号授权本机："
    tailscale up "${args[@]}" && ok "已登录" || err "tailscale up 失败"
  fi
}

print_pubkey_steps() { # alias user os pubkey
  local a="$1" u="$2" os="$3" pub="$4"
  case "$os" in
    windows)
      todo "把 ${a} 的公钥加到 Windows（管理员 PowerShell 中执行）：
      \$k = '$pub'
      # 若 $u 属于 Administrators 组：
      Add-Content -Encoding ascii C:\\ProgramData\\ssh\\administrators_authorized_keys \$k
      icacls C:\\ProgramData\\ssh\\administrators_authorized_keys /inheritance:r /grant 'Administrators:F' /grant 'SYSTEM:F'
      # 若是普通用户，则改为：Add-Content -Encoding ascii C:\\Users\\$u\\.ssh\\authorized_keys \$k
      完成后重跑：sudo ./install.sh hosts mounts fonts_win" ;;
    mac)
      todo "把 ${a} 的公钥加到 Mac：系统设置 → 通用 → 共享 → 打开「远程登录」，然后在 Mac 终端执行：
      mkdir -p ~/.ssh && echo '$pub' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys
      完成后重跑：sudo ./install.sh hosts mounts" ;;
    *)
      todo "把 ${a} 的公钥追加到 $u@${a} 的 ~/.ssh/authorized_keys：
      $pub
      完成后重跑：sudo ./install.sh hosts mounts" ;;
  esac
}

mod_hosts() {
  log "本地电脑 SSH（经 Tailscale）"
  mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"; touch "$HOME/.ssh/config"; chmod 600 "$HOME/.ssh/config"
  [[ ${#REMOTE_HOSTS[@]} -eq 0 ]] && { ok "未配置 REMOTE_HOSTS"; return; }
  local block=""
  for h in "${REMOTE_HOSTS[@]}"; do
    local a addr u os key
    a=$(host_field "$h" 1); addr=$(host_field "$h" 2); u=$(host_field "$h" 3); os=$(host_field "$h" 4)
    key="$HOME/.ssh/id_$a"
    [[ -f "$key" ]] || ssh-keygen -t ed25519 -N "" -C "$(hostname -s)->$a" -f "$key" -q
    block+="Host $a
    HostName $addr
    User $u
    IdentityFile $key
    IdentitiesOnly yes
    ServerAliveInterval 15
    ServerAliveCountMax 4
"
  done
  put_block "$HOME/.ssh/config" "vps-claude-env hosts" "$block"
  for h in "${REMOTE_HOSTS[@]}"; do
    local a addr u os
    a=$(host_field "$h" 1); addr=$(host_field "$h" 2); u=$(host_field "$h" 3); os=$(host_field "$h" 4)
    ssh-keygen -F "$addr" >/dev/null 2>&1 || ssh-keyscan -T 10 -t ed25519 "$addr" >> "$HOME/.ssh/known_hosts" 2>/dev/null
    if ssh -o BatchMode=yes -o ConnectTimeout=15 "$a" exit >/dev/null 2>&1; then
      ok "$a ($addr) SSH 连通"
    else
      warn "$a ($addr) 暂时无法免密登录"
      print_pubkey_steps "$a" "$u" "$os" "$(cat "$HOME/.ssh/id_$a.pub")"
    fi
  done
}

mod_mounts() {
  log "sshfs 挂载"
  [[ ${#MOUNTS[@]} -eq 0 ]] && { ok "未配置 MOUNTS"; return; }
  local lines=""
  for m in "${MOUNTS[@]}"; do
    local a rpath mp src
    a=$(host_field "$m" 1); rpath=$(host_field "$m" 2); mp=$(host_field "$m" 3)
    mkdir -p "$mp"
    src="${a}:${rpath}"
    lines+="${src// /\\040} ${mp// /\\040} fuse.sshfs defaults,_netdev,reconnect,ServerAliveInterval=15,ServerAliveCountMax=4,auto_cache,x-systemd.automount,x-systemd.mount-timeout=30 0 0
"
    ok "fstab: $src -> $mp"
  done
  put_block /etc/fstab "vps-claude-env mounts" "${lines%$'\n'}"
  systemctl daemon-reload
  for m in "${MOUNTS[@]}"; do
    local mp unit; mp=$(host_field "$m" 3)
    unit=$(systemd-escape -p --suffix=automount "$mp")
    systemctl restart "$unit" >/dev/null 2>&1
    if timeout 40 ls "$mp" >/dev/null 2>&1 && mountpoint -q "$mp"; then ok "$mp 可访问"
    else warn "$mp 暂不可访问（通常是对应电脑的 SSH 还没配好，或电脑未开机）"; fi
  done
}

mod_fonts_win() {
  log "Windows 商用中文字体（宋体/黑体/仿宋/楷体/微软雅黑）"
  local dest=/usr/share/fonts/truetype/windows; mkdir -p "$dest"
  local miss=()
  for f in "${WIN_FONTS[@]}"; do [[ -s "$dest/$f" ]] || miss+=("$f"); done
  if [[ ${#miss[@]} -eq 0 ]]; then ok "已就绪：${WIN_FONTS[*]}"; return; fi
  if [[ -n "${FONTS_LOCAL_DIR:-}" && -d "$FONTS_LOCAL_DIR" ]]; then
    for f in "${miss[@]}"; do
      local src; src=$(find "$FONTS_LOCAL_DIR" -maxdepth 1 -iname "$f" | head -1)
      [[ -n "$src" ]] && install -m 644 "$src" "$dest/$f" && ok "复制 $f"
    done
  elif [[ -n "${FONTS_FROM_HOST:-}" ]]; then
    if ! ssh -o BatchMode=yes -o ConnectTimeout=15 "$FONTS_FROM_HOST" exit >/dev/null 2>&1; then
      warn "无法连接 $FONTS_FROM_HOST，跳过字体复制（先完成 hosts 模块的公钥配置）"; return
    fi
    echo "  从 $FONTS_FROM_HOST 复制字体（经 Tailscale，可能需要几分钟）..."
    for f in "${miss[@]}"; do
      scp -q -o BatchMode=yes "${FONTS_FROM_HOST}:C:/Windows/Fonts/$f" "$dest/$f.part" \
        && mv "$dest/$f.part" "$dest/$f" && ok "复制 $f" || { rm -f "$dest/$f.part"; warn "复制 $f 失败"; }
    done
  else
    warn "未配置字体来源，跳过（将回退到 Noto 开源字体）"; return
  fi
  chmod 644 "$dest"/* 2>/dev/null; fc-cache -f >/dev/null
}

mod_git() {
  log "Git / GitHub"
  git config --global user.name "$GIT_USER_NAME"
  git config --global user.email "$GIT_USER_EMAIL"
  git config --global init.defaultBranch main
  git config --global core.quotepath false
  git config --global pull.rebase false
  ok "git 用户：$GIT_USER_NAME <$GIT_USER_EMAIL>"
  mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
  [[ -f "$GITHUB_SSH_KEY" ]] || ssh-keygen -t ed25519 -N "" -C "$(hostname -s)@github" -f "$GITHUB_SSH_KEY" -q
  put_block "$HOME/.ssh/config" "vps-claude-env github" "Host github.com
    HostName github.com
    User git
    IdentityFile $GITHUB_SSH_KEY
    IdentitiesOnly yes"
  chmod 600 "$HOME/.ssh/config"
  ssh-keygen -F github.com >/dev/null 2>&1 || ssh-keyscan -t ed25519 github.com >> "$HOME/.ssh/known_hosts" 2>/dev/null
  if [[ "$(ssh -o BatchMode=yes -o ConnectTimeout=15 -T git@github.com 2>&1)" == *"successfully authenticated"* ]]; then
    ok "GitHub SSH 已连通"
  elif gh auth status >/dev/null 2>&1 && gh ssh-key add "$GITHUB_SSH_KEY.pub" --title "$(hostname -s)" >/dev/null 2>&1; then
    ok "已通过 gh 把公钥上传到 GitHub"
  else
    warn "GitHub SSH 未连通"
    todo "打开 https://github.com/settings/ssh/new ，Title 填 $(hostname -s)，Key 粘贴：
      $(cat "$GITHUB_SSH_KEY.pub")"
  fi
  if gh auth status >/dev/null 2>&1; then
    gh config set -h github.com git_protocol ssh >/dev/null 2>&1; ok "gh 已登录，协议 ssh"
  else
    todo "登录 GitHub CLI：gh auth login -h github.com -p ssh -w   （浏览器输入验证码）"
  fi
}

mod_shell() {
  log "Shell 习惯（tmux 等）"
  install -m 644 "$REPO_DIR/dotfiles/tmux.conf" "$HOME/.tmux.conf"
  local rc="alias ll='ls -alF'
alias la='ls -A'"
  if [[ "${TMUX_AUTO_ATTACH:-1}" == "1" ]]; then
    rc+='
# SSH 登录自动进入 tmux 主会话（断线后 Claude Code 继续运行）
if [ -z "$TMUX" ] && [ -n "$SSH_CONNECTION" ] && [[ $- == *i* ]]; then
  tmux attach -t main 2>/dev/null || tmux new -s main
fi'
  fi
  put_block "$HOME/.bashrc" "vps-claude-env shell" "$rc"
  ok "~/.tmux.conf 与 ~/.bashrc 已更新"
}

# ---------------- check (read-only) ----------------
mod_check() {
  log "环境检查"
  local c fonts gh_ssh
  fonts=$(fc-list : family 2>/dev/null)
  gh_ssh=$(ssh -o BatchMode=yes -o ConnectTimeout=10 -T git@github.com 2>&1)
  for c in git gh node npm claude python3 soffice pdftotext pdftoppm convert sshfs tailscale tmux jq rg; do
    have "$c" && ok "$c" || err "缺少 $c"
  done
  python3 -c 'import docx, fitz, openpyxl, lxml' 2>/dev/null && ok "python: docx / fitz / openpyxl / lxml" || err "Python 文档库不全"
  for f in SimSun SimHei FangSong KaiTi "Microsoft YaHei" "Noto Serif CJK SC" "Times New Roman"; do
    grep -qF "$f" <<<"$fonts" && ok "字体 $f" || warn "缺字体 $f"
  done
  [[ "$(fc-match '仿宋_GB2312' family)" == *FangSong* ]] && ok "别名 仿宋_GB2312 -> FangSong" || warn "仿宋_GB2312 未映射到 FangSong（Windows 字体缺失时正常回退到 Noto）"
  tailscale status >/dev/null 2>&1 && ok "Tailscale 已连接" || err "Tailscale 未登录"
  [[ "$gh_ssh" == *successfully* ]] && ok "GitHub SSH" || err "GitHub SSH 未连通"
  gh auth status >/dev/null 2>&1 && ok "gh 已登录" || err "gh 未登录"
  for h in "${REMOTE_HOSTS[@]}"; do
    local a; a=$(host_field "$h" 1)
    ssh -o BatchMode=yes -o ConnectTimeout=15 "$a" exit >/dev/null 2>&1 && ok "SSH $a" || err "SSH $a 不通"
  done
  for m in "${MOUNTS[@]}"; do
    local mp; mp=$(host_field "$m" 3)
    timeout 40 ls "$mp" >/dev/null 2>&1 && mountpoint -q "$mp" && ok "挂载 $mp" || err "挂载 $mp 不可用"
  done
  [[ -f "$HOME/.claude/.credentials.json" ]] && ok "Claude Code 已登录" || warn "Claude Code 未登录（运行 claude 后 /login）"
}

ALL_MODULES=(proxy base swap node claude python office fonts_open tailscale git hosts mounts fonts_win shell)

summary() {
  echo
  if [[ ${#TODO[@]} -gt 0 ]]; then
    echo "${c_warn}━━━━ 需要你手动完成 ━━━━${c_0}"
    local i=1; for t in "${TODO[@]}"; do echo "$i. $t"; echo; ((i++)); done
  fi
  [[ ${#FAILED[@]} -gt 0 ]] && { echo "${c_err}失败项：${c_0}"; printf '  - %s\n' "${FAILED[@]}"; }
  [[ ${#FAILED[@]} -eq 0 && ${#TODO[@]} -eq 0 ]] && echo "${c_ok}全部完成。${c_0}"
  [[ ${#FAILED[@]} -eq 0 ]]
}

main() {
  local mods=("$@")
  [[ ${#mods[@]} -eq 0 ]] && mods=("${ALL_MODULES[@]}")
  case "${mods[0]}" in
    list) printf '%s\n' "${ALL_MODULES[@]}" check; exit 0 ;;
    check) mod_check; summary; exit $? ;;
  esac
  need_root
  for m in "${mods[@]}"; do
    m="${m//-/_}"
    if declare -F "mod_$m" >/dev/null; then "mod_$m"; else err "未知模块：$m（./install.sh list 查看）"; fi
  done
  summary
}

main "$@"
