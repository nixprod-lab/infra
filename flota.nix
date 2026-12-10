# Los datos de los dos servidores, en un solo lugar. Todos los módulos los
# leen de aquí (llegan como el argumento `flota`), así una IP nunca queda
# escrita a mano en dos archivos distintos.
#
# Antes de instalar, cambia todo lo marcado con CAMBIAR. Los datos de red
# salen del Ubuntu que entrega el proveedor (artículo 3):
#   ip -4 a   -> direccion        ip -4 r   -> gateway        lsblk -> disco
{
  # Correo para Let's Encrypt (te avisa si un certificado está por vencer).
  acmeEmail = "quijadajosed@gmail.com";

  # Repositorio que vigila comin en cada servidor (artículo 11).
  repo = "https://github.com/nixprod-lab/infra.git";

  app = {
    dominio = "nixprod-app.duckdns.org";
    ip = "77.216.242.19";
    red = {
      # Contabo: /32 aunque `ip -4 a` diga /17. Contabo no deja que dos VPS de
      # la misma subred se hablen directo; todo pasa por el gateway. Con /17,
      # la app y el watchdog no se ven ("no route to host").
      direccion = "77.216.242.19/32";
      gateway = "77.216.128.1"; # ip -4 r
      gatewayFueraDeSubred = true; # con /32 el gateway queda fuera de la subred
    };
    disco = "/dev/sda"; # lsblk
  };

  watchdog = {
    dominio = "nixprod-watchdog.duckdns.org";
    ip = "77.216.242.20";
    red = {
      direccion = "77.216.242.20/32";
      gateway = "77.216.128.1";
      gatewayFueraDeSubred = true;
    };
    disco = "/dev/sda";
  };
}
