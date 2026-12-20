# deepseek-harness-flake

Nix flake packaging for [DeepSeek Harness (`dsh`)](https://github.com/deepseek-ai/deepseek-harness) — DeepSeek AI 的开源 agent harness.

> dsh 处于 developer preview (rc) 阶段, 上游声明会有破坏性变更; 本 flake 跟随 npm 发布版本.

## 使用

**读者范围**: 想通过 Nix 安装/运行 dsh 的用户. 想了解打包实现或参与维护本仓库的人请读 [AGENTS.md](AGENTS.md).

```sh
# 直接运行 (Web UI 默认 http://127.0.0.1:3080)
nix run . -- web

# 或安装到 profile
nix profile install .    # 本地路径; push 到自己的 git 服务器后可换 github:/git+https: URL
dsh web
```

支持平台: `x86_64-linux`, `aarch64-linux`, `aarch64-darwin`.

## 提供什么

| Output | 说明 |
|---|---|
| `packages.<system>.dsh` (default) | `dsh` CLI, 打包自 npm 发布版 `@deepseek-ai/dsh`, 含 Web UI 与全部运行时依赖 |
| `devShells.<system>.default` | 维护本 flake 用的轻量 shell (nodejs/npm) |

## 关键特性

- **可复现**: npm 闭包由 fixed-output derivation 的哈希整体锁定 (lockless — 仓库不维护巨型 lockfile, semver 解析快照即哈希的输入).
- **沙箱内原生编译**: 闭包中唯一需要源码编译的 `node-pty` 在 nix 沙箱内用 nixpkgs 工具链构建 (macOS 上另编译 `spawn-helper`); Linux 的 `landlock-run` 沙箱二进制为上游分发的静态 musl 可执行文件, 无需处理; macOS 使用系统自带的 seatbelt (`/usr/bin/sandbox-exec`).
- **开箱即用**: wrapper 以 `node --expose-internals` 启动 (cordis loader 的 HMR 服务需要), 并把 `node`/`pnpm` 加入 PATH (`dsh plugin` 子命令需要 pnpm).

## 常见问题

- **API key**: 首次使用需配置 `DEEPSEEK_API_KEY` (或经 Web UI 的 Models 页面存储), 可选 `DEEPSEEK_BASE_URL` 覆盖端点.
- **用户数据**: dsh 运行时经 `$DSH_HOME` (默认 `~/.dsh`) 读写 profile 与插件, 不涉及 nix store.
- **遥测**: 如需关闭, 设置 `DSH_TELEMETRY_DISABLED=1`.

## 相关项目

- [deepseek-harness](https://github.com/deepseek-ai/deepseek-harness) — 上游
- 上游的官方安装通道是 `npx @deepseek-ai/dsh`; 本 flake 是第三方打包, 版本 pin 见 [npm/package.json](npm/package.json)