# Perfil de aislamiento de systemd reutilizable.
#
# Uso:  systemd.services.loki.serviceConfig = sandbox { escribe = [ "/var/lib/loki" ]; };
#
# Deja al servicio ver el sistema en solo lectura, sin dispositivos, sin
# capacidades de root, sin poder tocar el kernel ni crear namespaces, y con
# un filtro de syscalls. Cada servicio declara qué rutas necesita escribir
# y qué familias de sockets usa; todo lo demás queda cerrado.
#
# Se mide con: systemd-analyze security <servicio>
{ lib }:

{
  escribe ? [ ],
  sockets ? [
    "AF_INET"
    "AF_INET6"
    "AF_UNIX"
  ],
  extra ? { },
}:

lib.mapAttrs (_: lib.mkDefault) {
  ProtectSystem = "strict"; # todo el sistema de archivos en solo lectura…
  ReadWritePaths = escribe; # …salvo lo que el servicio declara
  ProtectHome = true;
  PrivateTmp = true;
  PrivateDevices = true;
  ProtectKernelTunables = true;
  ProtectKernelModules = true;
  ProtectKernelLogs = true;
  ProtectControlGroups = true;
  ProtectClock = true;
  ProtectHostname = true;
  ProtectProc = "invisible"; # no ve los procesos de otros usuarios
  ProcSubset = "pid";
  RestrictNamespaces = true;
  RestrictRealtime = true;
  RestrictSUIDSGID = true;
  LockPersonality = true;
  MemoryDenyWriteExecute = true;
  NoNewPrivileges = true;
  CapabilityBoundingSet = "";
  AmbientCapabilities = "";
  RestrictAddressFamilies = sockets;
  SystemCallArchitectures = "native";
  SystemCallFilter = [
    "@system-service"
    "~@privileged"
    "~@resources"
  ];
  # Una syscall prohibida devuelve "permiso denegado" en vez de matar el
  # proceso: muchos programas solo prueban si algo existe (Alloy prueba bpf()
  # al arrancar) y siguen sin esa función.
  SystemCallErrorNumber = "EPERM";
  UMask = "0077";
}
// extra
