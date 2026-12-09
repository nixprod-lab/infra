# Artículo 4: hardening base, común a los dos servidores.
{
  config,
  lib,
  pkgs,
  ...
}:

{
  # Opciones propias de este repo. Las comparten varios módulos.
  options.prod = {
    metricasLocales = lib.mkOption {
      type = lib.types.attrsOf lib.types.port;
      default = { };
      description = "Exporters en 127.0.0.1 (job -> puerto) que Alloy envía al watchdog.";
    };

    grupoTextfile = lib.mkOption {
      type = lib.types.str;
      default = "root";
      description = "Grupo que puede escribir métricas para node_exporter (el job de backup).";
    };

    vulnDemo = {
      enable = lib.mkEnableOption "el endpoint VULNERABLE /vuln.php (solo para la demo del artículo 10)";
      php = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "disable_functions de PHP (exec, shell_exec, system…).";
      };
      kernel = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = "Tetragon mata el proceso (si no, solo lo reporta).";
      };
    };
  };

  config = {
    # ---------------------------------------------------------- usuarios
    # Nadie puede crear un usuario a mano que sobreviva al siguiente despliegue.
    users.mutableUsers = false;
    users.users.root.hashedPassword = "!"; # root sin contraseña ni login

    users.users.ops = {
      isNormalUser = true;
      description = "Administración";
      extraGroups = [ "wheel" ];
      openssh.authorizedKeys.keyFiles = [ ../keys/ops.pub ];
    };

    # ops entra solo con llave y no tiene contraseña, así que sudo no puede
    # pedirla. Quien robe esa llave es root: guárdala bien (o en un FIDO2).
    security.sudo = {
      execWheelOnly = true;
      wheelNeedsPassword = false;
    };

    # --------------------------------------------------------------- SSH
    services.openssh = {
      enable = true;
      settings = {
        PasswordAuthentication = false; # la fuerza bruta no sirve
        KbdInteractiveAuthentication = false;
        PermitRootLogin = "no";
        AllowUsers = [ "ops" ];
        MaxAuthTries = 3;
        LoginGraceTime = 20;
        X11Forwarding = false;
        AllowAgentForwarding = false; # un servidor comprometido no usa tu agente
        # Necesario para el túnel de Grafana (artículo 8). Solo ops puede entrar.
        AllowTcpForwarding = lib.mkDefault false;
      };
    };

    # ---------------------------------------------------------- firewall
    # Denegar por defecto. mkForce: ningún módulo abre un puerto por su cuenta.
    networking.nftables.enable = true;
    networking.firewall = {
      enable = true;
      allowedTCPPorts = lib.mkForce [
        22
        80
        443
      ];
      allowedUDPPorts = lib.mkForce [ ];
      logRefusedConnections = false; # internet es ruido: no llenar el journal
    };

    # ------------------------------------------------- kernel (KSPP)
    # Solo las que no rompen Podman rootless ni Tetragon.
    boot.kernel.sysctl = {
      "kernel.kptr_restrict" = 2;
      "kernel.dmesg_restrict" = 1;
      "kernel.unprivileged_bpf_disabled" = 1;
      "net.core.bpf_jit_harden" = 2;
      "kernel.yama.ptrace_scope" = 1;
      "kernel.kexec_load_disabled" = 1;
      "kernel.sysrq" = 0;
      "fs.protected_hardlinks" = 1;
      "fs.protected_symlinks" = 1;
      "fs.protected_fifos" = 2;
      "fs.protected_regular" = 2;
      "fs.suid_dumpable" = 0;
      "net.ipv4.conf.all.rp_filter" = 1;
      "net.ipv4.conf.default.rp_filter" = 1;
      "net.ipv4.conf.all.accept_redirects" = 0;
      "net.ipv4.conf.default.accept_redirects" = 0;
      "net.ipv4.conf.all.send_redirects" = 0;
      "net.ipv4.conf.all.accept_source_route" = 0;
      "net.ipv6.conf.all.accept_redirects" = 0;
      "net.ipv6.conf.default.accept_redirects" = 0;
      "net.ipv4.tcp_syncookies" = 1;
      "net.ipv4.icmp_echo_ignore_broadcasts" = 1;
    };

    boot.tmp.cleanOnBoot = true;

    # --------------------------------------------------------------- Nix
    nix = {
      channel.enable = false; # todo viene del flake
      settings = {
        experimental-features = [
          "nix-command"
          "flakes"
        ];
        allowed-users = [ "@wheel" ]; # solo wheel habla con el daemon de Nix
        trusted-users = [ "@wheel" ];
        auto-optimise-store = true;
      };
      gc = {
        automatic = true;
        dates = "weekly";
        options = "--delete-older-than 14d";
      };
    };

    # ------------------------------------------- menos superficie de ataque
    environment.defaultPackages = lib.mkForce [ ];
    environment.systemPackages = with pkgs; [
      htop
      curl
      jq
    ];
    documentation.enable = false;
    programs.command-not-found.enable = false;

    time.timeZone = "UTC"; # logs comparables entre los dos servidores
    services.journald.settings.Journal = {
      SystemMaxUse = "1G";
      MaxRetentionSec = "1month";
    };

    system.stateVersion = "26.11";
  };
}
