# flake.nix — DeepSeek Harness (dsh) 的 Nix 打包 (npm 发布版路线).
#
# 职责边界: 声明 inputs (nixpkgs unstable), 暴露单一 package `dsh` 与轻量
# devShell. 版本 pin 在 ./npm/package.json (SSOT, eval 期读取); 闭包可复现
# 性由 npm-closure FOD 的 outputHash 锁定 (lockless, 见 AGENTS.md).
#
# 路线: 打包 npm 发布版而非源码构建 — pnpm monorepo 的 FOD 基建缺口, 且
# npm 闭包干净 (唯一原生模块 node-pty 在沙箱内编译). 完整决策见 AGENTS.md
# 「技术选型」.
{
  description = "DeepSeek Harness (dsh) — packaged from the npm release";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      lib = nixpkgs.lib;
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forAllSystems = lib.genAttrs systems;
    in
    {
      packages = forAllSystems (
        system:
        let
          dshPkgs = import ./pkgs/dsh { pkgs = nixpkgs.legacyPackages.${system}; };
        in
        {
          default = self.packages.${system}.dsh;
          dsh = dshPkgs.dsh system;
        }
      );

      devShells = forAllSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShellNoCC {
            packages = [ pkgs.nodejs ];
          };
        }
      );
    };
}
