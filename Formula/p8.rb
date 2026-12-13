# The Homebrew formula of P8 Build. This repository is its own tap:
#
#   brew tap percolation-labs/p8 https://github.com/Percolation-Labs/p8-build
#   brew install p8
#
# Once a release is accepted on every platform, its run writes the version line and the two sha256 lines
# (core/ci/release.sh accepted) and delivers them as the branch pr/release-<version>. Nobody edits them by hand.
class P8 < Formula
  desc "Parallel development for many agents on one trunk, with Git as the only record"
  homepage "https://github.com/Percolation-Labs/p8-build"
  version "0.0.15"

  on_macos do
    on_arm do
      url "https://github.com/Percolation-Labs/p8-build/releases/download/v#{version}/p8-darwin-arm64.tar.gz"
      sha256 "38ba674de0b7798324a0d00221d7fc866347f3f33a88f8adba95b1b3f9b95784" # darwin-arm64
    end
  end

  on_linux do
    on_intel do
      url "https://github.com/Percolation-Labs/p8-build/releases/download/v#{version}/p8-linux-x86_64.tar.gz"
      sha256 "657721fc07afd29f935b75158892eb2e7014f5e54bdb2b3a21feecde6133a030" # linux-x86_64
    end
  end

  depends_on "git"
  depends_on "python@3.13"

  def install
    # The tarball places itself, the same way core/ci/install.sh places it. The launcher calls the tool by
    # an address that stays the same across upgrades, because `p8 guard` writes it into a Git hook.
    system "sh", "core/ci/release.sh", "place", ".", prefix, opt_libexec/"p8"
  end

  def caveats
    <<~EOS
      p8 runs with the python3 on your PATH, and p8b build runs a project's tests with pytest from that
      same python3. Inside a virtual environment that is the project's own Python.

      Start a project:
        p8 init my-project --package myapp --modules store,orders
    EOS
  end

  test do
    system bin/"p8", "init", testpath/"demo", "--package", "demo", "--modules", "store"
    assert_predicate testpath/"demo/.p8/schematic.json", :exist?
    assert_match "build", shell_output("#{bin}/p8b --help")
  end
end
