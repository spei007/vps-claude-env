# vps-claude-env

把一台新装的 Ubuntu/Debian VPS 配成“远程文档工作站”：VPS 上运行 Claude Code，经 Tailscale + sshfs 直接读写本地 Windows / Mac 电脑上的文档，并具备生成、渲染 Word/Excel/PPT/PDF 所需的工具和中文字体。

所有与账号相关的个性化内容都在 `config.env`（不提交），仓库里只有模板 `config.example.env`。

## 装什么

| 模块 | 内容 |
|---|---|
| `proxy` | 可选 HTTP 代理（`/etc/profile.d/proxy.sh` + apt 代理），自动排除 Tailscale 网段 |
| `base` | git、gh、curl、jq、ripgrep、tmux、mosh、sshfs、build-essential、中英文 locale |
| `swap` | 内存 < 4G 且无 swap 时创建交换文件 |
| `node` | NodeSource Node.js（默认 26.x），npm 源 |
| `claude` | Claude Code（npm 全局）、`settings.json`（默认模型、状态栏）、把本仓库链接为技能 |
| `python` | python-docx、PyMuPDF、openpyxl、lxml、Pillow，pip 源 |
| `office` | LibreOffice writer/calc/impress、poppler、ImageMagick、qpdf |
| `fonts_open` | Noto CJK、文泉驿、AR PL 楷体、微软英文核心字体、字体别名（仿宋_GB2312、方正小标宋 等） |
| `tailscale` | 安装并登录 Tailscale |
| `git` | git 身份、GitHub 专用 SSH 密钥、gh 协议 |
| `hosts` | 为每台本地电脑生成专用密钥并写入 `~/.ssh/config` |
| `mounts` | sshfs 挂载（systemd automount，断线重连） |
| `fonts_win` | 从你的 Windows 电脑复制宋体/黑体/仿宋/楷体/微软雅黑（有版权，不进仓库） |
| `shell` | tmux 配置、SSH 登录自动进入 tmux、常用别名 |
| `check` | 只读检查全部项目 |

## 新 VPS 使用步骤

以 root 登录新 VPS（`sudo -i`）。

**1. 拉取仓库（仓库是私有的，先登录 GitHub CLI）**

```bash
apt-get update && apt-get install -y git gh
gh auth login -h github.com -p https -w -s admin:public_key
#   → 浏览器打开 https://github.com/login/device 输入屏幕上的验证码
gh repo clone spei007/vps-claude-env ~/vps-claude-env
cd ~/vps-claude-env
```

> 加 `admin:public_key` 权限后，脚本可以自动把本机 GitHub 公钥上传，无需手动去网页添加。

**2. 填写配置**

```bash
cp config.example.env config.env
vim config.env      # 主要核对：PROXY_URL、REMOTE_HOSTS、MOUNTS
```

**3. 安装**

```bash
./install.sh        # 全部模块；Tailscale 未配 authkey 时会打印登录链接，浏览器打开授权即可
```

脚本最后会列出 **需要你手动完成** 的事项，典型的是：

1. **把 VPS 的公钥加到本地电脑**（脚本会打印好可直接粘贴的 PowerShell / 终端命令），然后重跑：
   `./install.sh hosts mounts fonts_win`
2. **登录 Claude Code**：运行 `claude`，按提示登录（订阅账号用 `/login`）。

**4. 检查**

```bash
./install.sh check
```

之后在 VPS 上打开 `claude`，可以直接说“按 vps-claude-env 技能检查并修复环境”，Claude Code 会按 `SKILL.md` 处理。

## 本地电脑侧的准备

**Windows**

1. 安装并登录 Tailscale（与 VPS 同一账号）。
2. 设置 → 系统 → 可选功能 → 添加 **OpenSSH 服务器**；管理员 PowerShell 执行：
   ```powershell
   Start-Service sshd; Set-Service sshd -StartupType Automatic
   ```
3. 把 install.sh 打印的公钥加到 `C:\ProgramData\ssh\administrators_authorized_keys`（管理员账户）或 `C:\Users\<用户>\.ssh\authorized_keys`（普通账户）。

**Mac**

1. 安装并登录 Tailscale。
2. 系统设置 → 通用 → 共享 → 打开 **远程登录**。
3. 把 install.sh 打印的公钥追加到 `~/.ssh/authorized_keys`。
4. 在 `config.env` 的 `REMOTE_HOSTS`、`MOUNTS` 里取消 mac 那一行的注释并填写。

## 常用命令

```bash
./install.sh list                 # 列出模块
./install.sh fonts_win            # 只跑某几个模块
./install.sh check                # 只检查不修改
git pull && ./install.sh          # 更新后重跑（可重复执行）
```

## 不包含的内容

xray 等代理服务端、云厂商自带组件、第三方模型（Kimi 等）配置、时区设置、Claude Code 登录凭据、自定义业务技能、Windows 字体文件本身。
