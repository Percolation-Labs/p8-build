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
  version "0.0.20"

  on_macos do
    on_arm do
      url "https://github.com/Percolation-Labs/p8-build/releases/download/v#{version}/p8-darwin-arm64.tar.gz"
      sha256 "3e14bad0ce39e6012529270d757ad7ea88a1bfee7f43e47f61af90469c16bb9f" # darwin-arm64
    end
  end

  on_linux do
    on_intel do
      url "https://github.com/Percolation-Labs/p8-build/releases/download/v#{version}/p8-linux-x86_64.tar.gz"
      sha256 "e9b831e30a80843efe1e424d2d644a7241578591ef0821b72d2341da701b893c" # linux-x86_64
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
