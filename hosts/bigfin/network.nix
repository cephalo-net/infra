# Static public IPv4 from DigitalOcean (digitalocean/bigfin.tf). Matched by MAC, so the
# interface name does not matter. The private VPC interface is not used.
{ ... }:
{
  networking.useDHCP = false;
  networking.useNetworkd = true;
  systemd.network.networks."10-public" = {
    matchConfig.MACAddress = "a2:2b:62:be:63:85";
    address = [ "192.241.154.94/24" ];
    routes = [ { Gateway = "192.241.154.1"; } ];
    dns = [
      "1.1.1.1"
      "9.9.9.9"
    ];
    linkConfig.RequiredForOnline = "routable";
  };
}
