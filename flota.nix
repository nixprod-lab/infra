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
    ip = "203.0.113.10"; # CAMBIAR
    red = {
      direccion = "203.0.113.10/24"; # CAMBIAR (ip -4 a)
      gateway = "203.0.113.1"; # CAMBIAR (ip -4 r)
      gatewayFueraDeSubred = false; # true si el gateway no está en tu subred (pasa en Contabo)
    };
    disco = "/dev/sda"; # CAMBIAR si lsblk dice vda
  };

  watchdog = {
    dominio = "nixprod-watchdog.duckdns.org";
    ip = "203.0.113.20"; # CAMBIAR
    red = {
      direccion = "203.0.113.20/24"; # CAMBIAR
      gateway = "203.0.113.1"; # CAMBIAR
      gatewayFueraDeSubred = false;
    };
    disco = "/dev/sda"; # CAMBIAR si lsblk dice vda
  };
}
