# Artículo 10: Tetragon mata a php-fpm o node si intentan ejecutar un
# programa. Se engancha a security_bprm_check, que corre ANTES de que el
# programa nuevo empiece: el comando del atacante nunca llega a ejecutarse.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  php = pkgs.php;
  # Las imágenes hechas con Nix conservan las rutas del /nix/store: la ruta
  # que ve Tetragon dentro del contenedor es exactamente esta.
  noDebenEjecutar = [
    "${php.unwrapped}/bin/php-fpm"
    "${php}/bin/.php-fpm-wrapped"
    "${pkgs.nodejs_22}/bin/node"
  ];

  bloquear = config.prod.vulnDemo.kernel;
  socket = "unix:///run/tetragon/tetragon.sock";
  nombrePolitica = "bloquear-exec-desde-app";

  politica = pkgs.writeTextDir "${nombrePolitica}.yaml" (
    builtins.toJSON {
      apiVersion = "cilium.io/v1alpha1";
      kind = "TracingPolicy";
      metadata.name = nombrePolitica;
      spec.kprobes = [
        {
          call = "security_bprm_check";
          syscall = false;
          args = [
            {
              index = 0;
              type = "linux_binprm";
            }
          ];
          selectors = [
            {
              matchBinaries = [
                {
                  operator = "In";
                  values = noDebenEjecutar;
                }
              ];
              # En la demo sin prevención solo REPORTA: se ve que lo vio todo.
              matchActions = [ { action = if bloquear then "Sigkill" else "Post"; } ];
            }
          ];
        }
      ];
    }
  );

  # El hueco de arranque: systemd no da a Tetragon por arrancado hasta que
  # la política está activa en el kernel.
  esperarPolitica = pkgs.writeShellScript "tetragon-esperar-politica" ''
    for _ in $(seq 1 120); do
      ${pkgs.tetragon}/bin/tetra --server-address ${socket} tracingpolicy list -o json 2>/dev/null \
        | ${pkgs.jq}/bin/jq -e '.policies[] | select(.name == "${nombrePolitica}" and .state == "TP_STATE_ENABLED")' >/dev/null \
        && exit 0
      sleep 0.5
    done
    echo "La política de Tetragon no se cargó en 60 s" >&2
    exit 1
  '';

  replicas = [
    "podman-notes-api-a"
    "podman-notes-api-b"
    "podman-php-web-a"
    "podman-php-web-b"
  ];
in
{
  systemd.services = {
    tetragon = {
      description = "Tetragon: bloqueo de ejecución con eBPF";
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        ExecStart = lib.escapeShellArgs [
          "${pkgs.tetragon}/bin/tetragon"
          "--tracing-policy-dir=${politica}"
          "--enable-tracing-policy-crd=false" # no hay Kubernetes
          "--enable-process-ns"
          "--export-filename=/var/log/tetragon/tetragon.log"
          "--export-file-perm=644"
          ''--export-allowlist={"event_set":["PROCESS_KPROBE"]}''
          "--server-address=${socket}"
          "--health-server-address=127.0.0.1:6789"
        ];
        ExecStartPost = esperarPolitica;
        Restart = "always";
        RuntimeDirectory = "tetragon";
        LogsDirectory = "tetragon";
        StateDirectory = "tetragon";
      };
    };
  }
  # Fail-closed: sin Tetragon protegiendo, la app no arranca.
  // lib.genAttrs replicas (_: {
    requires = [ "tetragon.service" ];
    after = [ "tetragon.service" ];
  });

  environment.systemPackages = [ pkgs.tetragon ]; # tetra, para inspeccionar

  # Los eventos de Tetragon también van a Loki (alertas EjecucionEnApp y
  # EjecucionBloqueada en el watchdog).
  environment.etc."alloy/tetragon.alloy".text = ''
    local.file_match "tetragon" {
      path_targets = [{
        __path__ = "/var/log/tetragon/tetragon.log",
        job      = "tetragon",
        host     = "${config.networking.hostName}",
      }]
    }

    loki.source.file "tetragon" {
      targets    = local.file_match.tetragon.targets
      forward_to = [loki.write.watchdog.receiver]
    }
  '';
}
