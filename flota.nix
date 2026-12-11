# Los datos de los dos servidores, en un solo lugar. Todos los módulos los
# leen de aquí (llegan como el argumento `flota`), así una IP nunca queda
# escrita a mano en dos archivos distintos.
#
# Antes de instalar, cambia todo lo marcado con CAMBIAR. Los datos de red
# salen del Ubuntu que entrega el proveedor (artículo 3):
#   ip -4 a   -> direccion        ip -4 r   -> gateway        lsblk -> disco
{
  # Correo para Let's Encrypt (te avisa si un certificado está por vencer).
  acmeEmail = "tu-correo@example.com"; # CAMBIAR

  # Repositorio que vigila comin en cada servidor (artículo 11).
  repo = "https://github.com/nixprod-lab/infra.git"; # CAMBIAR: tu copia de este repo

  app = {
    dominio = "nixprod-app.duckdns.org"; # CAMBIAR
    ip = "203.0.113.10"; # CAMBIAR
    red = {
      # Contabo: /32 aunque `ip -4 a` diga /17. Contabo no deja que dos VPS de
      # la misma subred se hablen directo; todo pasa por el gateway. Con /17,
      # la app y el watchdog no se ven ("no route to host").
      direccion = "203.0.113.10/32"; # CAMBIAR
      gateway = "203.0.113.1"; # CAMBIAR: ip -4 r
      gatewayFueraDeSubred = true; # con /32 el gateway queda fuera de la subred
    };
    disco = "/dev/sda"; # lsblk
  };

  watchdog = {
    dominio = "nixprod-watchdog.duckdns.org"; # CAMBIAR
    ip = "203.0.113.20"; # CAMBIAR
    red = {
      direccion = "203.0.113.20/32"; # CAMBIAR
      gateway = "203.0.113.1"; # CAMBIAR
      gatewayFueraDeSubred = true;
    };
    disco = "/dev/sda";
  };
}
