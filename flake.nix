{
  description = "cephalo-net infrastructure: NixOS hosts (pulled by each node), tailnet policy and DigitalOcean (OpenTofu)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Only for packages that must be current, such as Claude Code.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    # Secrets encrypted in this repository (docs/secret-layer.md).
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Hosted services (docs/service-layer.md). Private repositories in cephalo-net, read with a
    # short-lived GitHub App token (CI: .github/actions/sources; locally: access-tokens in nix.conf).
    # services.nix places each service on a node.
    karin-ink = {
      url = "github:cephalo-net/karin.ink";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    wedding = {
      url = "github:cephalo-net/wedding";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nikopoulos-xyz = {
      url = "github:cephalo-net/nikopoulos.xyz";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    freshrss.url = "github:cephalo-net/freshrss";
    cephalo-hello = {
      url = "github:cephalo-net/cephalo-hello";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    cephalo-map = {
      url = "github:cephalo-net/cephalo-map";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    openrouter-proxy = {
      url = "github:cephalo-net/openrouter-proxy";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    karin-studio = {
      url = "github:cephalo-net/karin-studio";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.karin-ink.follows = "karin-ink"; # the draft starts from the deployed site
    };
    # Public: the CVE harness (home/peter.nix, on nautilus) and its status page (docs/cve.md).
    cephalo-cve = {
      url = "github:cephalo-net/cephalo-cve";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs =
    {
      self,
      nixpkgs,
      disko,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      hosts = [
        "cuttlefish"
        "nautilus"
        "bigfin"
      ];
      forHosts = f: nixpkgs.lib.genAttrs hosts f;
    in
    {
      nixosConfigurations = forHosts (
        host:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit self inputs;
            cephaloServices = import ./services.nix { inherit inputs; };
          };
          modules = [
            disko.nixosModules.disko
            inputs.sops-nix.nixosModules.sops
            ./hosts/${host}
          ];
        }
      );

      checks.${system} = {
        lockout = import ./tests/lockout.nix { inherit pkgs self; };
        confined = import ./tests/confined.nix { inherit pkgs self; };
      };

      # Tools for the operator layer (docs/operator-layer.md). CI runs them through `nix develop -c`.
      devShells.${system}.default = pkgs.mkShell {
        packages = [
          pkgs.opentofu
          pkgs.doctl
          pkgs.jq
          pkgs.sops
          pkgs.age
          pkgs.ssh-to-age
        ];
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
