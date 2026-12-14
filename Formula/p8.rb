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
  version "0.0.17"

  on_macos do
    on_arm do
      url "https://github.com/Percolation-Labs/p8-build/releases/download/v#{version}/p8-darwin-arm64.tar.gz"
      sha256 "c49bf9fc1c15618352928732c2db34daf2f7979afba5c329099461d71d166c7c" # darwin-arm64
    end
  end

  on_linux do
    on_intel do
      url "https://github.com/Percolation-Labs/p8-build/releases/download/v#{version}/p8-linux-x86_64.tar.gz"
      sha256 "09d1027c050d6ab3744ee847995445a51c56e782645e7d63b5d3befd20b5a3a7" # linux-x86_64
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
