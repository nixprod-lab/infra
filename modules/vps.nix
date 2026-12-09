# Artículo 3: lo que necesita cualquier VPS para instalarse con
# nixos-anywhere: el disco (disko), la red del proveedor y el arranque.
{
  config,
  flota,
  modulesPath,
  ...
}:

let
  yo = flota.${config.networking.hostName};
  red = yo.red;
in
{
  imports = [
    "${modulesPath}/profiles/qemu-guest.nix" # casi todos los VPS son KVM
    "${modulesPath}/profiles/headless.nix"
  ];

  # GPT con arranque híbrido: la partición bios para máquinas con BIOS y la
  # ESP para las que usan UEFI. Así funciona en cualquier proveedor.
  disko.devices.disk.main = {
    type = "disk";
    device = yo.disco;
    content = {
      type = "gpt";
      partitions = {
        bios = {
          size = "1M";
          type = "EF02";
        };
        ESP = {
          size = "512M";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            mountpoint = "/boot";
            mountOptions = [ "umask=0077" ];
          };
        };
        root = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            mountpoint = "/";
          };
        };
      };
    };
  };

  boot.loader.grub = {
    enable = true;
    efiSupport = true;
    efiInstallAsRemovable = true;
    configurationLimit = 10;
  };

  # La red se escribe a mano: al borrar el disco se va la que dejó el proveedor.
  networking.useDHCP = false;
  networking.useNetworkd = true;
  systemd.network.networks."10-wan" = {
    matchConfig.Name = "en* eth*";
    address = [ red.direccion ];
    dns = [
      "1.1.1.1"
      "9.9.9.9"
    ];
    networkConfig.IPv6AcceptRA = false;
    routes = [
      {
        Gateway = red.gateway;
        GatewayOnLink = red.gatewayFueraDeSubred; # la trampa de Contabo
      }
    ];
  };

  services.qemuGuest.enable = true;

  # Let's Encrypt: al activarlo aceptas sus términos.
  security.acme = {
    acceptTerms = true;
    defaults.email = flota.acmeEmail;
  };
}
