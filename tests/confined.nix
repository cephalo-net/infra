# A service with its own sandboxes and an egress list (modules/services.nix) in a VM: it reaches what
# services.nix lists and nothing else, and bubblewrap works in it.
{ pkgs, self }:
let
  probe = pkgs.writeShellApplication {
    name = "probe";
    runtimeInputs = [
      pkgs.bubblewrap
      pkgs.coreutils
      pkgs.curl
      pkgs.python3
    ];
    text = ''
      cd "$HOME"
      get() { if curl -sk -m 5 -o /dev/null "$@"; then echo open; else echo closed; fi; }
      {
        echo "listed-port $(get http://127.0.0.1:8090/)"
        echo "other-port $(get http://127.0.0.1:9990/status.json)"
        echo "other-port-v6 $(get 'http://[::1]:9990/')"
        echo "listed-name $(get https://site.test/)"
        echo "listed-host-other-port $(get http://site.test:81/)"
        echo "other-host $(get https://192.168.1.3/)"
        echo "nix-daemon $([[ -e /nix/var/nix/daemon-socket/socket ]] && echo open || echo closed)"
        echo "tailscaled $([[ -e /run/tailscale ]] && echo open || echo closed)"
        echo "sandbox $(bwrap --unshare-all --ro-bind /nix/store /nix/store --proc /proc --dev /dev --tmpfs /tmp ${pkgs.coreutils}/bin/echo works 2>&1)"
      } >result
      exec python3 -m http.server --bind 127.0.0.1 "$PORT"
    '';
  };
  source = {
    packages.${pkgs.stdenv.hostPlatform.system}.probe = probe;
    cephalo.services.probe = {
      kind = "exec";
      exec.sandboxes = true;
      health.path = "/result";
    };
  };
  web = port: {
    wantedBy = [ "multi-user.target" ];
    serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 -m http.server --bind :: --directory /var/empty ${toString port}";
  };
in
pkgs.testers.runNixOSTest {
  name = "confined";
  node.pkgsReadOnly = false;
  node.specialArgs = {
    inherit self;
    inherit (self) inputs;
    cephaloServices.probe = {
      inherit source;
      node = "machine";
      port = 8095;
      grant.sandboxes = true;
      egress = {
        local = [ 8090 ];
        https."site.test" = "192.168.1.2";
      };
    };
  };

  nodes.machine = {
    imports = [
      ../modules/services.nix
      self.inputs.sops-nix.nixosModules.sops
    ];
    services.tailscale.enable = true;
    systemd.services = {
      cephalo-tailnet-serve.enable = false;
      listed = web 8090;
      other = web 9990;
      probe.after = [
        "listed.service"
        "other.service"
      ];
    };
  };
  # Two addresses: only one of them is listed.
  nodes.site = {
    networking.firewall.enable = false;
    networking.interfaces.eth1.ipv4.addresses = [
      {
        address = "192.168.1.3";
        prefixLength = 24;
      }
    ];
    systemd.services.plain = web 81;
    services.nginx = {
      enable = true;
      virtualHosts."site.test" = {
        onlySSL = true;
        sslCertificate = "${pkgs.path}/nixos/tests/common/acme/server/acme.test.cert.pem";
        sslCertificateKey = "${pkgs.path}/nixos/tests/common/acme/server/acme.test.key.pem";
        root = "/var/empty";
      };
    };
  };

  testScript = ''
    site.start()
    site.wait_for_unit("nginx.service")
    site.wait_for_open_port(81)
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_open_port(8090)
    machine.wait_for_open_port(9990)
    # From the node itself all of them answer, so "closed" below means the rules.
    for url in ["http://127.0.0.1:9990/", "http://[::1]:9990/", "https://192.168.1.3/", "http://192.168.1.2:81/"]:
        machine.wait_until_succeeds(f"curl -sk -o /dev/null '{url}'", timeout=60)
    machine.succeed("systemctl restart probe.service")
    machine.wait_for_open_port(8095)
    result = machine.succeed("curl -sf http://127.0.0.1:8095/result")
    print(result)
    assert result.splitlines() == [
        "listed-port open",
        "other-port closed",
        "other-port-v6 closed",
        "listed-name open",
        "listed-host-other-port closed",
        "other-host closed",
        "nix-daemon closed",
        "tailscaled closed",
        "sandbox works",
    ], result

    with subtest("A firewall reload keeps the rules, and without them the service does not start"):
        machine.succeed("systemctl reload-or-restart firewall.service", "iptables -C out-probe -j REJECT")
        assert machine.succeed("iptables -S OUTPUT | grep -c out-probe").strip() == "1"
        machine.succeed("iptables -F out-probe")
        machine.fail("systemctl restart probe.service")
  '';
}
