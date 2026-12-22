cask "binky" do
  version "1.8.0"
  # Refresh this checksum when publishing `Binky-{version}.zip` via `./release.sh`
  # (a local ad-hoc build can produce a different hash than the signed release artifact).
  sha256 "5667a367037a1c6a006cfb8495b06530e4db0c48fcc8eae4064eb0adc6bc7cd3"

  url "https://github.com/heyderekj/binky/releases/download/v#{version}/Binky-#{version}.zip"
  name "Binky"
  desc "Downloads inbox organizer — sort, route, tag, and review files"
  homepage "https://binkyfiles.com/"

  depends_on macos: :sonoma

  app "Binky.app"
end
