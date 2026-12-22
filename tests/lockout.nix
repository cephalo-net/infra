# Boots the shared host configuration (without the GPU) in a VM and checks the
# things that would lock us out or break deploys.
{ pkgs, self }:
pkgs.testers.runNixOSTest {
  name = "cuttlefish-lockout";

  node.specialArgs = {
    inherit self;
    inherit (self) inputs;
    cephaloServices = { };
  };
  node.pkgsReadOnly = false; # modules/base.nix sets nixpkgs.config.allowUnfree

  nodes.machine =
    { ... }:
    {
      imports = [
        ../modules
        ../modules/server.nix
        self.inputs.sops-nix.nixosModules.sops
      ];
      cephalo.gpu.enable = false;
      networking.hostName = "cuttlefish";
      system.stateVersion = "26.11";
      # root's password file does not exist in the VM, so root stays locked. That is fine here.
      virtualisation.memorySize = 2048;
      # No auth key in the VM: no automatic tailnet join.
      services.tailscale.authKeyFile = pkgs.lib.mkForce null;
      # Not logged in to a tailnet, so `tailscale serve` cannot publish the status port.
      cephalo.tailnet.extraPorts = pkgs.lib.mkForce [ ];
      # No pointer to apply in the VM: the agent only reads and reports.
      cephalo.pull.mode = "dry-run";
      # No admin key in the VM: the servers' check secret is left out.
      sops.secrets = pkgs.lib.mkForce { };
    };

  testScript = ''
    machine.wait_for_unit("multi-user.target")

    with subtest("Tailscale runs and the firewall trusts tailscale0"):
        machine.wait_for_unit("tailscaled.service")
        machine.succeed("iptables -S nixos-fw | grep -- '-i tailscale0 -j nixos-fw-accept'")

    with subtest("No sshd on the LAN"):
        machine.fail("systemctl is-active sshd.service")

    with subtest("No local user can become root; there is no deploy user"):
        machine.fail("su peter -s /bin/sh -c 'sudo -n true'")
        machine.fail("id deploy")
        machine.fail("nix config show trusted-users | grep -w deploy")

    with subtest("peter's environment and the remote control service are installed"):
        machine.wait_for_unit("home-manager-peter.service")
        machine.succeed("test -x /etc/profiles/per-user/peter/bin/claude")
        machine.succeed("test -f /home/peter/.config/systemd/user/claude-remote-control.service")
        machine.succeed("test -f /etc/ld-nix.so.2 || test -e /lib64/ld-linux-x86-64.so.2")

    with subtest("The remote control service creates ~/Projects on a fresh install"):
        machine.wait_until_succeeds("test -d /home/peter/Projects", timeout=60)

    with subtest("The pull agent runs in dry-run and reports on its status endpoint"):
        machine.wait_for_unit("cephalo-pull-status.service")
        machine.succeed("systemctl start cephalo-pull.service")
        # No network in the VM: the agent cannot read its pointer, says so, and does not fail.
        import json
        status = json.loads(machine.succeed("curl -sf http://127.0.0.1:9990/status.json"))
        assert status["mode"] == "dry-run" and status["state"] == "unreachable", status

    with subtest("Ident names the service that owns a connection"):
        machine.succeed("systemd-run --unit=ident-client bash -c 'exec 5<>/dev/tcp/127.0.0.1/9990; /run/current-system/sw/bin/sleep 600'")
        port = machine.wait_until_succeeds("ss -Htn state established 'dport = :9990' | awk '{print $3}' | grep -o '[0-9]*$'", timeout=60).strip()
        assert port.isdigit() and int(port) > 0, port
        ask = "exec 5<>/dev/tcp/127.0.0.1/113; printf '%s , 9990\\r\\n' {} >&5; timeout 10 cat <&5"
        answer = machine.succeed("bash -c \"" + ask.format(port) + "\"")
        assert answer.strip().endswith(": USERID : UNIX : ident-client"), answer
        answer = machine.succeed("bash -c \"" + ask.format(1) + "\"")
        assert "ERROR : NO-USER" in answer, answer

    with subtest("peter may pause and resume the pull agent, and nothing else"):
        machine.succeed("su peter -s /bin/sh -c 'systemctl stop cephalo-pull.timer'")
        machine.succeed("su peter -s /bin/sh -c 'systemctl start cephalo-pull.timer'")
        machine.fail("su peter -s /bin/sh -c 'systemctl stop tailscaled.service'")

    with subtest("No failed units"):
        machine.succeed("test -z \"$(systemctl --failed --no-legend --plain)\"")
  '';
}
