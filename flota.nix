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
      direccion = "77.216.242.19/17"; # ip -4 a
      gateway = "77.216.128.1"; # ip -4 r
      gatewayFueraDeSubred = false; # true si el gateway no está en tu subred (pasa en algunos VPS de Contabo)
    };
    disco = "/dev/sda"; # lsblk
  };

  watchdog = {
    dominio = "nixprod-watchdog.duckdns.org";
    ip = "77.216.242.20";
    red = {
      direccion = "77.216.242.20/17";
      gateway = "77.216.128.1";
      gatewayFueraDeSubred = false;
    };
    disco = "/dev/sda";
  };
}
