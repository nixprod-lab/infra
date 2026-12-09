{
  description = "nixprod-lab/infra: un servidor para la app y otro que lo vigila";

  inputs = {
    # Rama estable. flake.lock fija el commit exacto: actualizar es cambiar
    # ese archivo en un PR que pasa por el CI (artículo 11).
    nixpkgs.url = "https://channels.nixos.org/nixos-26.11/nixexprs.tar.xz";

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    comin = {
      url = "github:nlewo/comin";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Las apps viven en sus propios repos. flake.lock fija el commit exacto
    # de cada una: desplegar una versión nueva es un PR que cambia ese lock
    # (lo abre .github/workflows/actualizar-app.yml cuando la app lo pide).
    # follows: las apps usan NUESTRO nixpkgs, así node y php tienen la misma
    # ruta del /nix/store que bloquea Tetragon (hosts/app/tetragon.nix).
    notes-api = {
      url = "github:nixprod-lab/notes-api";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    php-web = {
      url = "github:nixprod-lab/php-web";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      sops-nix,
      comin,
      disko,
      notes-api,
      php-web,
      ...
    }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      lib = nixpkgs.lib;
      flota = import ./flota.nix;
      apps = {
        notesApi = notes-api.packages.${system}.default;
        phpWeb = php-web.packages.${system}.default;
      };

      servidor =
        nombre: extra:
        lib.nixosSystem {
          inherit system;
          specialArgs = { inherit flota apps; };
          modules = [
            sops-nix.nixosModules.sops
            comin.nixosModules.comin
            disko.nixosModules.disko
            ./modules/base.nix
            ./modules/vps.nix
            ./modules/crowdsec.nix
            ./modules/agente.nix
            ./modules/gitops.nix
            ./hosts/${nombre}
            { networking.hostName = nombre; }
          ]
          ++ extra;
        };
    in
    {
      nixosConfigurations = {
        app = servidor "app" [ ];
        watchdog = servidor "watchdog" [ ];

        # Artículo 10: la app con un endpoint VULNERABLE a propósito (/vuln.php).
        # Nunca va a main: se aplica a mano durante la demo y se vuelve a `app`.
        #   app-vulndemo         sin ninguna prevención (Tetragon solo reporta)
        #   app-vulndemo-php     + disable_functions de PHP
        #   app-vulndemo-kernel  + Tetragon mata el proceso
        app-vulndemo = servidor "app" [ { prod.vulnDemo = { enable = true; php = false; kernel = false; }; } ];
        app-vulndemo-php = servidor "app" [ { prod.vulnDemo = { enable = true; php = true; kernel = false; }; } ];
        app-vulndemo-kernel = servidor "app" [ { prod.vulnDemo = { enable = true; php = false; kernel = true; }; } ];
      };

      checks.${system} = {
        # Artículo 5 y 11: ningún archivo de secrets/ puede estar en claro.
        secretos-cifrados = pkgs.runCommand "secretos-cifrados" { } ''
          estado=0
          for f in ${./secrets}/*/*.yaml; do
            # Cada valor antes del bloque "sops:" tiene que ser ENC[...].
            if ! grep -q '^sops:' "$f" \
              || ! awk '/^sops:/{exit} /^[^ #][^:]*: / && $0 !~ /ENC\[/ {malo=1} END{exit malo}' "$f"; then
              echo "NO CIFRADO: $f"; estado=1
            fi
          done
          [ $estado -eq 0 ] && touch $out
        '';
        app = self.nixosConfigurations.app.config.system.build.toplevel;
        watchdog = self.nixosConfigurations.watchdog.config.system.build.toplevel;
      };

      devShells.${system}.default = pkgs.mkShell {
        packages = with pkgs; [
          sops
          age
          ssh-to-age
          apacheHttpd # htpasswd: hashes bcrypt para nginx y rest-server
          openssl
          restic
          jq
          nixos-rebuild-ng
        ];
        shellHook = ''
          # Tu llave age de administrador (artículo 5). NUNCA va en el repo.
          export SOPS_AGE_KEY_FILE="''${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
        '';
      };

      formatter.${system} = pkgs.nixfmt;
    };
}
