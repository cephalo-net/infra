{
  description = "cephalo-net infrastructure: NixOS hosts (deploy-rs), tailnet policy and DigitalOcean (OpenTofu)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    deploy-rs = {
      url = "github:serokell/deploy-rs";
      inputs.nixpkgs.follows = "nixpkgs";
    };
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
    openclaw = {
      url = "github:cephalo-net/openclaw";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs =
    {
      self,
      nixpkgs,
      deploy-rs,
      disko,
      ...
    }@inputs:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      deployPkg = deploy-rs.packages.${system}.default;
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

      # deploy-rs: CI connects as `deploy` over Tailscale SSH and activates as root.
      deploy.nodes = forHosts (host: {
        hostname = host;
        sshUser = "deploy";
        sshOpts = [
          "-o"
          "StrictHostKeyChecking=accept-new"
        ];
        remoteBuild = true; # the host builds; GitHub only evaluates
        autoRollback = true;
        magicRollback = true;
        # nautilus (a 2.5" HDD) took over 60 s to install the boot loader on 2026-12-21.
        confirmTimeout = 300;
        profiles.system = {
          user = "root";
          path = deploy-rs.lib.${system}.activate.nixos self.nixosConfigurations.${host};
        };
      });

      checks.${system} = {
        # No deploy-rs deployChecks: both of its checks embed the system path,
        # so they would build the whole system (CUDA included) on the GitHub
        # runner. deploy-rs validates the deploy definition when it deploys.
        lockout = import ./tests/lockout.nix { inherit pkgs self; };
      };

      packages.${system} = {
        apply = pkgs.writeShellApplication {
          name = "apply";
          runtimeInputs = [
            deployPkg
            pkgs.openssh
            pkgs.coreutils
            pkgs.gnused
          ];
          text = builtins.readFile ./scripts/apply.sh;
        };
        health = pkgs.writeShellApplication {
          name = "health";
          runtimeInputs = [
            pkgs.openssh
            pkgs.coreutils
          ];
          text = builtins.readFile ./scripts/health.sh;
        };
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
