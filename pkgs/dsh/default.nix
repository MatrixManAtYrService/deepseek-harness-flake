# default.nix (pkgs/dsh/) — dsh 包族的组装入口.
#
# 职责边界: 接线 fetcher 与构建, 把 nix system 映射到 npm os/cpu 与对应闭包
# hash; 版本 SSOT 是仓库根 npm/package.json (eval 期读取, 无双写). 上游
# 版本前进时只改 npm/package.json, 再刷新下方对应平台的 closureHash.
{
  pkgs,
}:
let
  npmClosure = import ./npm-closure.nix { inherit (pkgs) lib stdenv nodejs; };
  dshPackage = import ./dsh.nix {
    inherit (pkgs)
      lib
      stdenv
      makeWrapper
      nodejs
      python3
      pnpm
      ;
  };

  # 版本 SSOT: npm/package.json 中 @deepseek-ai/dsh 的 pin
  npmDir = ../../npm;
  version =
    (builtins.fromJSON (builtins.readFile (npmDir + "/package.json"))).dependencies."@deepseek-ai/dsh";

  # per-platform npm 闭包 hash — 升级上游后置空 → nix build 报 got: sha256-xxx → 回填.
  # (各平台的 optional 平台包不同, hash 必然不同; lockless 模式下
  # hash 即 lockfile — 它锁定整个 semver 解析快照)
  # key = "<npm os>-<npm cpu>"; 闭包按目标平台过滤, 与构建主机无关.
  closureHash = {
    linux-x64 = "sha256-ZIgTQFt+ux72XBYPkuqtjpDaZkMrfZTTaGrBDw0NRLc=";
    linux-arm64 = "sha256-bJoA92FMHRCdY30dqFQzmtL/nhmzMloeaOHNU53Qi0s=";
    darwin-arm64 = "sha256-sRXHHJXaK8XJa9UihFW7EttZ5xy+f+ux7Q4/1O2CCoY=";
  };

  # nix system → npm os/cpu (x86_64-darwin: nixpkgs-unstable 26.11 起不再支持)
  platformOf = {
    x86_64-linux = { os = "linux"; cpu = "x64"; };
    aarch64-linux = { os = "linux"; cpu = "arm64"; };
    aarch64-darwin = { os = "darwin"; cpu = "arm64"; };
  };
in
{
  # per-system 包工厂: flake.nix 以 `dshPkgs.dsh system` 求值
  dsh =
    system:
    let
      platform = platformOf.${system} or (throw "dsh flake: unsupported system ${system}");
      inherit (platform) os cpu;
    in
    dshPackage {
      pname = "dsh";
      inherit version;
      closure = npmClosure {
        pname = "dsh";
        inherit version npmDir os cpu;
        hash = closureHash."${os}-${cpu}";
      };
    };
}
