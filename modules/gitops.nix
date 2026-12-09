# Artículo 11: despliegue por pull. Cada servidor revisa `main` cada minuto,
# construye SU configuración (la que se llama como su hostname) y la aplica.
# El CI nunca entra a los servidores: no hay llaves de producción en GitHub.
{ flota, ... }:

{
  services.comin = {
    enable = true;
    remotes = [
      {
        name = "origin";
        url = flota.repo;
        branches.main.name = "main";
        poller.period = 60;
      }
    ];
  };
}
