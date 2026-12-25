{
  mkUpdater,
  gnupg,
  lib,
  stdenv,
  callPackage,
  stdenvNoCC,
  makeShellWrapper,
  replaceVars,
  formatelf,
  inotify-tools,
  curl,
  libxcrypt-legacy,
  nspr,
  nss,
  zlib,
  withQt ? false,
  chatgpt-unwrapped ? callPackage ./unwrapped.nix { inherit withQt; },
  commandLineArgs ? "",
  # Pin an external CLI even when the login session still exports an older path.
  codexCliPath ? null,
  # Supplied by nixpkgs forks that package it; see its meta.longDescription.
  gbm-zygote-preload ? null,
}:

let
  # Libraries the downloaded codex-primary-runtime expects from the host.
  runtimeLibs = [
    stdenv.cc.cc.lib
    zlib
    libxcrypt-legacy
    curl
    nss
    nspr
  ];
  executable =
    if stdenv.hostPlatform.isDarwin then
      "${chatgpt-unwrapped}/Applications/ChatGPT.app/Contents/MacOS/ChatGPT"
    else
      "${chatgpt-unwrapped}/bin/chatgpt";
  patchRuntime = replaceVars ./patch-runtime.sh {
    autoFormatelf = "${formatelf.bin}/bin/auto-formatelf";
    inotifywait = "${inotify-tools}/bin/inotifywait";
    dynamicLinker = "${stdenv.cc.bintools}/nix-support/dynamic-linker";
    libc = "${stdenv.cc.libc}/lib";
    libs = lib.concatMapStringsSep " " (p: "${lib.getLib p}/lib") runtimeLibs;
  };
in
stdenvNoCC.mkDerivation {
  pname = "chatgpt";
  inherit (chatgpt-unwrapped) version;

  dontUnpack = true;

  nativeBuildInputs = [ makeShellWrapper ];

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin"
    makeShellWrapper ${executable} "$out/bin/chatgpt" \
      ${
        lib.optionalString (codexCliPath != null) "--set CODEX_CLI_PATH ${lib.escapeShellArg codexCliPath}"
      } \
      ${lib.optionalString stdenv.hostPlatform.isLinux "--run '. ${patchRuntime}' --set-default DOTNET_SYSTEM_GLOBALIZATION_INVARIANT 1"} \
      ${
        lib.optionalString (stdenv.hostPlatform.isLinux && gbm-zygote-preload != null)
          "--prefix LD_PRELOAD : ${gbm-zygote-preload}/lib/gbm-zygote-preload.so --set GBM_ZYGOTE_PRELOAD_EXE ${chatgpt-unwrapped}/lib/chatgpt/.ChatGPT-wrapped"
      } \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform=wayland}}" \
      --add-flags ${lib.escapeShellArg commandLineArgs}
    ${lib.optionalString stdenv.hostPlatform.isLinux ''
      ln -s ${chatgpt-unwrapped}/share "$out/share"
    ''}
    ${lib.optionalString stdenv.hostPlatform.isDarwin ''
      mkdir -p "$out/Applications"
      ln -s ${chatgpt-unwrapped}/Applications/ChatGPT.app \
        "$out/Applications/ChatGPT.app"
    ''}

    runHook postInstall
  '';

  passthru = {
    category = "AI Coding Agents";
    updater = mkUpdater {
      kind = "script";
      tools = [ gnupg ];
    };
    unwrapped = chatgpt-unwrapped;
    inherit patchRuntime;
  };

  inherit (chatgpt-unwrapped) meta;
}
