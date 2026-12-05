cask "flyt" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/@REPOSITORY@/releases/download/v#{version}/Flyt-macos.zip"
  name "Flyt"
  desc "Focus and break timer"
  homepage "https://github.com/@REPOSITORY@"

  depends_on macos: :tahoe

  app "Flyt.app"

  preflight_steps do
    run "/usr/bin/xattr", args: ["-dr", "com.apple.quarantine", "{{staged_path}}/Flyt.app"]
  end
end
