# Draft of Casks/hashmark.rb in shipyard-media/homebrew-tap:
#   brew install --cask shipyard-media/tap/hashmark
# version and sha256 are set for each release (release.yml, or the tap's own workflow).
cask "hashmark" do
  version "1.0.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/shipyard-media/hashmark/releases/download/v#{version}/Hashmark.dmg",
      verified: "github.com/shipyard-media/hashmark/"
  name "Hashmark"
  desc "Markdown editor and reader with a command-line tool"
  homepage "https://hashmarkmd.com/"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Hashmark.app"
  # The full command (with --wait, piped input and its MCP server), inside the app.
  binary "#{appdir}/Hashmark.app/Contents/Helpers/hashmark"

  # An App Store copy keeps its documents' settings in ~/Library/Containers/com.toddw.Hashmark,
  # which is left alone. The extensions' folders below hold only their caches.
  zap trash: [
    "~/Library/Application Scripts/com.toddw.Hashmark.QuickLook",
    "~/Library/Application Scripts/com.toddw.Hashmark.Thumbnail",
    "~/Library/Caches/com.toddw.Hashmark",
    "~/Library/Containers/com.toddw.Hashmark.QuickLook",
    "~/Library/Containers/com.toddw.Hashmark.Thumbnail",
    "~/Library/HTTPStorages/com.toddw.Hashmark",
    "~/Library/Preferences/com.toddw.Hashmark.plist",
    "~/Library/Saved Application State/com.toddw.Hashmark.savedState",
    "~/Library/WebKit/com.toddw.Hashmark",
  ]
end
