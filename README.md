# Codex 一直显示 Reconnecting？在 Windows 上检查本机代理

浏览器能打开 ChatGPT，Codex 发消息却反复重连。一次实际排查中，我们先确认本机代理能连到目标服务，再把代理地址写进 Codex 的 `.env`。完全退出并重新打开 Codex 后，对话恢复正常。

**适用情况**　Windows 上已经装有你信任的本地代理软件，且它提供 HTTP 或混合代理端口。只提供 SOCKS、需要代理认证或由单位统一管理网络的环境，请先核对相应设置。

## 为什么这样做有用

浏览器和 Codex 各组件获取代理设置的方式可能不同。浏览器能联网，只能证明浏览器选用的路径可用。通过环境变量显式指定代理，可以让支持这些变量的网络组件在启动时选用已验证的本机端口。

```text
Codex 启动 → 读取 .env → 本机 HTTP 代理 → 建立 CONNECT 隧道 → 与目标服务协商 TLS
```

## 1. 找到代理端口并验证连接

### 用脚本自动检查

下载并查看 [Test-CodexProxy.ps1](./Test-CodexProxy.ps1)，在文件所在目录打开 PowerShell 7，运行下面的命令。

```powershell
.\Test-CodexProxy.ps1
```

脚本从 Windows 手动代理设置中查找指向 `127.0.0.1` 或 `localhost` 的端口。若使用 PAC、TUN 或没有开启系统代理，可在代理软件中查找 **HTTP 端口** 或 **混合端口**，再手动指定。下文的 `7890` 仅作示例。

```powershell
.\Test-CodexProxy.ps1 -Port 7890
```

脚本先测试本机 TCP 端口，再通过代理向 `chatgpt.com` 和 `api.openai.com` 各发送一次不带登录凭据的 GET 请求。它不会读取 Codex 登录文件、打印响应正文或改写配置。两个端点均返回 HTTP 响应后，脚本会显示可供核对的配置示例。

### 不运行脚本也可以手动检查

如果系统执行策略限制脚本，直接使用以下命令即可。先把第一行的端口改为本机实际值。

```powershell
$port = 7890
Test-NetConnection -ComputerName 127.0.0.1 -Port $port -InformationLevel Quiet
curl.exe -q --silent --proxy "http://127.0.0.1:$port" --noproxy "localhost,127.0.0.1,::1" --connect-timeout 5 --max-time 12 --output NUL --write-out "CONNECT=%{http_connect} HTTP=%{http_code} TLS=%{ssl_verify_result}" "https://chatgpt.com/backend-api/codex/responses"
$LASTEXITCODE
```

### 怎么看结果

| 结果 | 能确认什么 |
| --- | --- |
| TCP 成功 | 本机有程序监听该端口。还要确认它支持 HTTP 代理。 |
| curl 退出码为 `0`，`CONNECT=200`，手动检查显示 `TLS=0` | 代理建立了隧道，TLS 证书校验通过。脚本会显示 `TLS=OK`。 |
| `HTTP=401` 或 `405` | 服务端返回了未认证或请求方法不允许的响应。匿名 GET 可能出现这些结果，仍需在 Codex 中验证实际对话。 |
| `403`、`429` 或 `5xx` | 已收到响应，访问限制、限流或服务故障仍可能阻止使用。 |
| 连接失败或证书错误 | 先检查端口、代理协议、网络策略和证书信任链。保留 TLS 校验。 |

## 2. 只修改 Codex 的配置

在 PowerShell 中运行以下命令，在本机用记事本打开配置文件。使用自定义 `CODEX_HOME` 时会优先采用该目录。文件不存在时，确认新建并保存为 `.env`，留意不要多出 `.txt` 后缀。

```powershell
$codexDir = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
notepad.exe (Join-Path $codexDir '.env')
```

已有文件请先在本地备份。只更新同名变量，保留其他内容，避免重复定义。已有 `NO_PROXY` 时将本机地址合并进去。将示例中的两处端口替换成刚才测通的端口。

```dotenv
HTTP_PROXY=http://127.0.0.1:7890
HTTPS_PROXY=http://127.0.0.1:7890
NO_PROXY=localhost,127.0.0.1,::1
```

- `HTTP_PROXY` 和 `HTTPS_PROXY` 分别为 HTTP 和 HTTPS 请求指定代理。
- `HTTPS_PROXY` 的值以 `http://` 开头，表示本机代理入口使用 HTTP 协议。访问 HTTPS 目标时，客户端仍在代理隧道内建立 TLS 连接。
- `NO_PROXY` 让本机通信直连，避免把本地组件间的请求交给代理。

无需修改 Windows 全局环境变量。**不要把真实的 `.env`、登录文件、订阅链接或原始日志上传到 GitHub。**

## 3. 完全退出、重启并验证

[Codex 启动代码中的 `load_dotenv`](https://github.com/openai/codex/blob/main/codex-rs/arg0/src/lib.rs) 会在进程启动时加载配置。已经运行的进程可能仍使用旧设置。

1. 保持代理软件运行，保存工作并等待其他任务结束。
2. 完全退出 Codex。若仍有托盘图标，从托盘菜单退出。
3. 重新启动 Codex，新建对话，发一条消息，再让它生成一段较长的回答。
4. 确认回答能持续输出并正常结束。匿名探测无法验证登录状态、WebSocket 或长时间流式传输。

**若还有重连**，先检查端口是否变化、文件是否位于实际的 Codex 配置目录，再查看 [OpenAI 服务状态](https://status.openai.com/)。如果短请求都成功但长回答中断，继续检查代理对 WebSocket 和长连接的支持及空闲超时设置。

**如何撤销**　恢复备份，或只撤销本次新增的三项设置并恢复旧值，然后完全重启 Codex。配置中保存的是固定端口，代理软件更换端口后要重新检测并更新。

---

参考资料包括 [OpenAI Codex 启动源码](https://github.com/openai/codex/blob/main/codex-rs/arg0/src/lib.rs) 和 [curl 输出字段说明](https://curl.se/docs/manpage.html#-w)。不同版本和组件的代理行为可能不同。本教程记录了一次实际有效的修复过程。
