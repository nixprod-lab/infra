# El watchdog (artículos 7, 8 y 9): recibe logs, métricas y backups de la
# app, la vigila desde fuera y avisa al teléfono.
#
#   https://<watchdog>/ingesta/logs/...   ─► Loki         ┐ solo la IP de la app
#   https://<watchdog>/ingesta/metricas   ─► Prometheus   │ + usuario y contraseña
#   https://<watchdog>/ingesta/backups/   ─► rest-server  ┘
#   https://<watchdog>/                   ─► ntfy (el teléfono, con su login)
#
#   Grafana no se publica: ssh -L 3000:127.0.0.1:3000 ops@<watchdog>
{ lib, ... }:

{
  imports = [
    ./ingesta.nix
    ./prometheus.nix
    ./alertas.nix
    ./loki.nix
    ./backups.nix
    ./grafana.nix
  ];

  # Solo túneles hacia este servidor (-L), para entrar a Grafana. El resto
  # de reenvíos sigue cerrado.
  services.openssh.settings.AllowTcpForwarding = lib.mkForce "local";
}
