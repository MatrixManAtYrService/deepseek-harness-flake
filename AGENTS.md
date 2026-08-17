# AGENTS.md — deepseek-harness-flake 实现文档

面向本仓库的维护者. 用户接口文档见 [README.md](README.md).

## 术语表

| 术语 | 含义 |
|---|---|
| **dsh** | DeepSeek Harness CLI (`@deepseek-ai/dsh`), 上游项目 |
| **npm 闭包** | `@deepseek-ai/dsh` 在 npm 上的传递依赖全集; lockless 模式下由 npm-closure FOD 的 outputHash 整体锁定 (semver 解析快照) |
| **FOD** | Fixed Output Derivation, nix 中允许网络的构建单元, 靠 outputHash 保证可复现 |
| **profile** | dsh 的配置层叠目录 (`$DSH_HOME/profiles/<name>`), 用户数据, 不进 store |
| **bundle patch** | dsh 的插件组合层 (`cordis.patch.yml`), 上游概念 |

## 技术选型 (决策记录)

**打包 npm 发布版, 而非源码构建** — 关键决策, 勿轻率推翻:

- 源码是 pnpm monorepo, 依赖 `patchedDependencies` (node-pty 补丁)、`allowBuilds` 白名单、vendored workspace overrides (`link:vendor/...`) 等 pnpm 专属特性; nixpkgs 的 pnpm FOD 基建 (`fetchPnpmDeps`/`pnpmConfigHook`, 26.05 起) 尚未覆盖这些, 自造拆分对一个 developer-preview 且高频迭代的项目维护成本过高.
- npm 发布闭包干净 (v0.1.0-rc.6: ~530 包, linux/x64): 唯一需源码编译的原生模块是 `node-pty`; `landlock-run` 是静态 musl 二进制; `koffi` 仅被 win32 代码路径引用 (Linux 死代码).
- 上游对用户的发布通道就是 npm (`npx @deepseek-ai/dsh`), 与本 flake 打包对象一致.

若未来要切源码构建 (如需要打补丁), 需重新评估 pnpm 基建成熟度.

## 核心抽象与文件职责

```
flake.nix              # outputs 组装: packages.dsh + devShell; nixpkgs unstable
npm/package.json       # ★ 版本 pin 的 SSOT — 上游升级只改这里, 再刷 default.nix 的 per-cpu closureHash
pkgs/dsh/default.nix   # 包族组装入口: 接线 stdenv 工具, eval 期读取 version, 声明 per-cpu closureHash
pkgs/dsh/npm-closure.nix  # FOD: npm install --ignore-scripts → node_modules 树 (lockless, 无 lockfile)
pkgs/dsh/dsh.nix       # 主包: 复制闭包 + 沙箱编译 node-pty + bin wrapper
```

数据流: `npm/` (pin) → FOD (闭包, hash 校验) → `dsh.nix` (构建) → `$out/lib/dsh/node_modules` + `$out/bin/dsh`.

## 逻辑契约

1. **npm-closure FOD** (`npm-closure.nix`): 输入只有 `npmDir`/`cpu` + hash (pname/version 仅用于命名); lockless — 沙箱内 `npm install` 做 semver 解析, 解析快照由 outputHash 整体锁定; `--ignore-scripts` 保证不执行任何生命周期脚本 (网络与副作用只发生在 FOD 内); `dontFixup = true` (fixup 会注入 store 引用, 违反 FOD 约束).
2. **node-pty 编译** (`dsh.nix` buildPhase): npm 的 Linux 发布不带 prebuilt, 用 nodejs 自带的 node-gyp + `--nodedir="${nodejs}"` 离线编译; Linux 只需要 `build/Release/pty.node` (`spawn-helper` 是 macOS-only 的 gyp target, 见上游 binding.gyp).
3. **wrapper**: `node --expose-internals` 是必需的 — cordis loader 的 HMR 服务要访问 Node 内部模块加载器 (`vendor/loader/src/internal.ts` 的两条通道: `--expose-internals` 或 `node-addon-require-builtin` addon; 后者的预编译二进制在 node 22.23/24.18 上不可用, 实测报 "no-getter"). PATH 携带 `node`+`pnpm` (`dsh plugin` 把参数转发给 pnpm).
4. **koffi 跳过 install 脚本是安全的**: dsh 中 koffi 仅出现在 fs-local / session-persistence-jsonl 的 `win32.ts` 路径.

## 行为准则 (维护 SOP)

### 升级上游版本

1. 改 `npm/package.json` 中 `@deepseek-ai/dsh` 的版本 pin
2. 改 `pkgs/dsh/default.nix` 中对应 cpu 的 `closureHash` (version 已由 npm/package.json 自动读取) — hash 置空 → `nix build .#dsh` 报 `got: sha256-...` → 回填; x64/arm64 各一个
3. `nix build .#dsh` + 冒烟: `result/bin/dsh --version` / `dsh web` 起服务 curl 200
4. (可选审计) lockless 下无 lock diff 可看; 对比新旧解析快照:
   `diff /nix/store/<旧闭包>/node_modules/.package-lock.json /nix/store/<新闭包>/node_modules/.package-lock.json`

### 验证基线 (check 循环)

- `nix flake check` — 结构合法
- `nix build .#dsh` — 构建通过
- `result/bin/dsh --version` / `--help` — CLI 可用
- `DSH_HOME=$(mktemp -d) result/bin/dsh web --port <p>` 后 `curl -fsS http://127.0.0.1:<p>/` = 200 — Web 完整
- (可选深验证) mock SSE LLM + `--profile headless` 回路, 见 git 历史中的验证记录

### 已知边界

- 仅 Linux x64/arm64 (上游 landlock 预编译二进制仅覆盖这两者; macOS 无 landlock).
- `node-addon-require-builtin` 的预编译 addon 失效时走 `--expose-internals` 通道; 若未来 addon 修复, wrapper 仍可保留该 flag (无副作用).
- 上游 rc 版本间可能有配置格式破坏性变更 — 升级后务必跑完整冒烟.
- lockless 代价: 无 substituter 的 from-scratch 重建会重新解析当前 registry, 传递依赖在 semver 范围内发新版本即 hash mismatch (fail-closed). 缓解: 自建 binary cache 缓存 FOD 输出, 或接受偶发 hash 刷新.
