{
  description = "Dev environment for noosxe/gpu-usage — a Noctalia v5 bar widget plugin";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      each = nixpkgs.lib.genAttrs systems;
      pkgsFor = system: import nixpkgs { inherit system; };

      # Tools for developing a Noctalia (Luau) plugin.
      tools = pkgs: with pkgs; [
        luau      # Luau interpreter/compiler — runs .luau + syntax/type checks
        luau-lsp  # language server + static analysis (luau-lsp analyze)
        stylua    # formatter (nix fmt)
        taplo     # TOML linter/formatter (plugin.toml)
        jq        # JSON validation (translations/*.json)
      ];
    in {
      devShells = each (system:
        let pkgs = pkgsFor system; in {
          default = pkgs.mkShell {
            packages = tools pkgs;
            shellHook = ''
              echo "noctalia-plugin-gpu-usage dev shell - luau, luau-lsp, stylua, taplo, jq"
            '';
          };
        });

      # `nix fmt` → stylua across the plugin
      formatter = each (system: (pkgsFor system).stylua);
    };
}
