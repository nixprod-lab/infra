# Artículo 10: archivo VULNERABLE a propósito. Ejecuta lo que llegue en ?cmd=
# y simula una RCE en PHP o en una de sus librerías. Es su propia derivación:
# en la configuración normal ni siquiera existe en el disco.
{ pkgs }:

pkgs.writeTextDir "vuln/vuln.php" ''
  <?php
  // VULNERABLE A PROPÓSITO: ejecuta lo que llegue en ?cmd=
  header('Content-Type: text/plain; charset=utf-8');
  echo shell_exec(($_REQUEST['cmd'] ?? 'id') . ' 2>&1');
''
