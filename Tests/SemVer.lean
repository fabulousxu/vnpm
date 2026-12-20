import Vnpm.SemVer.Increment
import Vnpm.SemVer.Order

namespace Tests.SemVer

open Vnpm.SemVer

private def version (s : String) : IO Version := do
  let some v := parse s | throw (IO.userError s!"cannot parse {s}")
  return v

def run : IO Unit := do
  unless valid "v1.2.3-rc.2+build.000" == some "1.2.3-rc.2" &&
      clean "=v1.2.3" == some "1.2.3" && valid "1.02.003beta" true == some "1.2.3-beta" do
    throw (IO.userError "version normalization")
  for bad in ["1.0", "1.02.3", "1.0.0-03", "1.2.3-foo.", "1.2.3+", "9007199254740992.0.0"] do
    unless (parse bad).isNone do throw (IO.userError s!"accepted {bad}")
  let sequence ← ["1.0.0-alpha", "1.0.0-alpha.1", "1.0.0-alpha.beta", "1.0.0-beta",
    "1.0.0-beta.2", "1.0.0-beta.11", "1.0.0-rc.1", "1.0.0"].mapM version
  for left in sequence, right in sequence.tail do
    unless cmp left right == .lt && cmp right left == .gt do throw (IO.userError "prerelease order")
  let one ← version "1.0.0+build.1"
  let two ← version "1.0.0+build.2"
  unless cmp one two == .eq && cmpBuild one two == .lt do throw (IO.userError "build metadata")
  let a ← version "1.0.0-9007199254740992.1"
  let b ← version "1.0.0-9007199254740993.5"
  let c ← version "1.0.0-9007199254740992.9"
  unless !a.regular && !b.regular && cmp a b == .eq && cmp b c == .eq && cmp a c == .lt do
    throw (IO.userError "lost the npm large-number boundary")
  IO.println "Strict and loose SemVer, precedence and JS rounding tests passed."

  -- semver/classes/semver.js inc, also used by libnpmversion.
  for (raw, action, id, expected) in [
      ("1.0.0-beta", "major", "", "1.0.0"), ("1.0.0-beta", "minor", "", "1.0.0"),
      ("1.0.1-beta.2", "patch", "", "1.0.1"), ("1.0.1+build", "prepatch", "rc", "1.0.2-rc.0"),
      ("1.2.3-rc.3", "prerelease", "rc", "1.2.3-rc.4"),
      ("1.2.3-rc.4", "prerelease", "alpha", "1.2.3-alpha.0"),
      ("1.0.0-alpha.1.a", "pre", "", "1.0.0-alpha.2.a"),
      ("1.0.0-9007199254740991", "pre", "", "1.0.0-9007199254740991.0")] do
    unless inc raw action false id == some expected do
      throw (IO.userError s!"incorrect {action} of {raw} with {id}")
  unless inc "1.2.3" "release" == none && inc "1.0.0" "pre" true "a..b" == none &&
      inc "1.0.0-rc" "prerelease" false "rc" .omitted == none &&
      inc "1.0.0" "prerelease" false "rc" .one == some "1.0.1-rc.1" do
    throw (IO.userError "prerelease base or error")
  IO.println "SemVer increment and release tests passed."

end Tests.SemVer
