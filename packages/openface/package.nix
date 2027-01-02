{
  lib,
  buildGoModule,
  fetchFromGitHub,
  makeWrapper,
  versionCheckHook,
  versionCheckHomeHook,
}:

buildGoModule rec {
  pname = "openface";
  version = "0.5.2";

  src = fetchFromGitHub {
    owner = "openface-ai";
    repo = "openface";
    tag = "v${version}";
    hash = "sha256-+KsjEs2dP9ZAKIqWioDXtn30h1Qgh5s0W0OC3krQkV4=";
  };

  vendorHash = "sha256-8mAQQdUVkaIVswg8+dOJ0L4YtNVQa90DJ3+tHFVNVF4=";

  subPackages = [
    "cmd/openface"
    "cmd/openface-api"
    "cmd/openface-seeder"
  ];

  env.CGO_ENABLED = "0";

  ldflags = [
    "-s"
    "-w"
  ];

  nativeBuildInputs = [ makeWrapper ];

  # The Nix store is read-only, thus `openface update` cannot replace the binary.
  postInstall = ''
    wrapProgram $out/bin/openface --set-default OPENFACE_NO_UPDATE_CHECK 1
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [
    versionCheckHook
    versionCheckHomeHook
  ];
  versionCheckProgramArg = [ "--version" ];

  passthru.category = "Utilities";

  meta = with lib; {
    description = "Censorship-resistant BitTorrent archive, CLI and Hugging Face proxy for open-weight AI models";
    homepage = "https://openface.co";
    changelog = "https://github.com/openface-ai/openface/releases/tag/v${version}";
    license = licenses.mit;
    sourceProvenance = with sourceTypes; [ fromSource ];
    maintainers = with maintainers; [ kiara ];
    mainProgram = "openface";
    platforms = platforms.unix;
  };
}
