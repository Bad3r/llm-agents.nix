{
  lib,
  stdenv,
  flake,
  fetchFromGitHub,
  installAgentSkills,
  rustPlatform,
  zig_0_16,
  xcbuild,
  cctools,
  installShellFiles,
  libnotify,
  versionCheckHook,
  versionCheckHomeHook,
}:

# crates/ghostty-vt/build.rs shells out to `zig build` to compile vendored libghostty-vt.
rustPlatform.buildRustPackage (finalAttrs: {
  pname = "herdr";
  version = "0.9.5";

  src = fetchFromGitHub {
    owner = "herdrdev";
    repo = "herdr";
    tag = "v${finalAttrs.version}";
    hash = "sha256-N7e7oCKxeCoxek6UT8Lweq16rSsQQi34QMb7C2iNpm8=";
  };

  cargoHash = "sha256-a6DgQodo+qa5yg/d+yMfsM9EUv2LQRFrqZgmwgVxggE=";

  # Pre-fetched Zig package cache for the vendored libghostty-vt, so zig can
  # build offline.  fetchDeps is a fixed-output derivation, so this does not
  # require import-from-derivation (disabled repo-wide).
  zigDeps = zig_0_16.fetchDeps {
    inherit (finalAttrs) pname version;
    src = "${finalAttrs.src}/vendor/libghostty-vt";
    fetchAll = true;
    hash = "sha256-Cy0DdSvce+fhOFIfxHMQGF2b2j16UkS27UpGbfC42XI=";
  };

  nativeBuildInputs = [
    zig_0_16
    installShellFiles
    installAgentSkills
  ]
  ++ lib.optionals stdenv.hostPlatform.isDarwin [
    # zig's macOS SDK detection shells out to xcode-select/xcrun; xcbuild
    # provides nix-native shims that answer with the nixpkgs apple-sdk.
    xcbuild
    # libghostty-vt's CombineArchivesStep runs `libtool` on Darwin.
    cctools
  ];

  # zig's setup hook overrides buildPhase/installPhase with `zig build`,
  # but here zig is only invoked indirectly from build.rs.  Keep cargo's
  # phases.
  dontUseZigBuild = true;
  dontUseZigInstall = true;
  dontUseZigCheck = true;
  dontUseZigConfigure = true;

  # build.rs passes an explicit -Dtarget that zig treats as a cross target,
  # so build-time helper executables (uucode_build_tables) get linked against
  # the FHS dynamic loader path which doesn't exist in the sandbox.  Drop the
  # flag so zig uses the native target and picks up the wrapped libc paths,
  # but keep Zig's CPU baseline explicit to avoid build-host CPU features
  # leaking into the output.
  postPatch = ''
    substituteInPlace crates/ghostty-vt/build.rs \
      --replace-fail '.arg("build")' '.arg("build")
          .arg("-Dcpu=baseline")' \
      --replace-fail '.arg(format!("-Dtarget={zig_target}"))' ""

    # Release, announcement and agent-manifest checks stay off whatever the
    # config says.
    substituteInPlace src/app/mod.rs \
      --replace-fail 'background_updates && !cfg!(debug_assertions)' \
        'background_updates && !cfg!(debug_assertions) && cfg!(test)'
  ''
  + lib.optionalString stdenv.hostPlatform.isLinux ''
    substituteInPlace src/platform/linux.rs \
      --replace-fail 'let mut cmd = command("notify-send");' \
        'let mut cmd = command("${libnotify}/bin/notify-send");'

    # Bundled Zig runtimes cause overlapping FDEs with ld.bfd 2.46.
    substituteInPlace vendor/libghostty-vt/src/build/GhosttyLibVt.zig \
      --replace-fail 'lib.bundle_compiler_rt = true;' 'lib.bundle_compiler_rt = false;' \
      --replace-fail 'lib.bundle_ubsan_rt = true;' 'lib.bundle_ubsan_rt = false;'
  '';

  preBuild = ''
    export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-global-cache"
    export ZIG_LOCAL_CACHE_DIR="$TMPDIR/zig-local-cache"
    mkdir -p "$ZIG_GLOBAL_CACHE_DIR" "$ZIG_LOCAL_CACHE_DIR"
    cp -rL ${finalAttrs.zigDeps} "$ZIG_GLOBAL_CACHE_DIR/p"
    chmod -R u+w "$ZIG_GLOBAL_CACHE_DIR/p"
  '';

  # Tests spawn PTYs / interact with the terminal and don't work in the
  # sandbox.
  doCheck = false;

  dontInstallAgentSkills = true;

  postInstall =
    lib.optionalString (stdenv.buildPlatform.canExecute stdenv.hostPlatform) ''
      installShellCompletion --cmd herdr \
        --bash <("$out/bin/herdr" completion bash) \
        --fish <("$out/bin/herdr" completion fish) \
        --zsh <("$out/bin/herdr" completion zsh)
    ''
    # Ship the per-agent hook/plugin sources so users can wire them up
    # declaratively (e.g. home-manager) instead of running `herdr integrate`.
    + ''
      installSkill skills/herdr
      install -d "$out/share/herdr"
      cp -r src/integration/assets "$out/share/herdr/integrations"
      find "$out/share/herdr/integrations" -name '*.test.ts' -delete
    '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [
    versionCheckHook
    versionCheckHomeHook
  ];

  postInstallCheck = ''
    test -f "$out/share/skills/herdr/herdr/SKILL.md"
  '';

  passthru.category = "Workflow & Project Management";

  meta = {
    description = "Terminal workspace manager for AI coding agents";
    homepage = "https://herdr.dev";
    changelog = "https://github.com/herdrdev/herdr/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.asl20;
    maintainers = with flake.lib.maintainers; [ murlakatam ];
    mainProgram = "herdr";
    sourceProvenance = [ lib.sourceTypes.fromSource ];
    platforms = lib.platforms.linux ++ lib.platforms.darwin;
  };
})
