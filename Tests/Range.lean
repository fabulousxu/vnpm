import Vnpm.SemVer.Relations
import Vnpm.SemVer.RangeParse

namespace Tests.Range

open Vnpm.SemVer

private def parseRange (s : String) (includePre := false) : IO Range := do
  let some r := Range.parse s false includePre | throw (IO.userError s!"invalid range {s}")
  return r

def run : IO Unit := do
  for (raw, expected) in [
      ("", "*"), ("^1.2.3", ">=1.2.3 <2.0.0-0"), ("^0.0.3", ">=0.0.3 <0.0.4-0"),
      ("~> 1.2", ">=1.2.0 <1.3.0-0"), ("1 - 2.3", ">=1.0.0 <2.4.0-0"),
      ("1.2.x || 3", ">=1.2.0 <1.3.0-0||>=3.0.0 <4.0.0-0"),
      ("^ = 1.0.3+a.b", ">=1.0.3 <2.0.0-0"), ("<0.0.0-0 || *", "*")] do
    unless Range.valid raw == some expected do throw (IO.userError s!"normalization of {raw}")
  for bad in ["bad", "1.x.3", "1.2.", "9007199254740992", ">=alpha", "!=1.2.3"] do
    unless (Range.parse bad).isNone do throw (IO.userError s!"accepted range {bad}")
  let r ← parseRange ">=1.0.0-beta.1 <2 || ^3.0.0"
  unless r.satisfies "1.0.0-rc" && !r.satisfies "1.0.1-rc" && !r.satisfies "2.0.0" &&
      r.satisfies "3.1.2" && !r.satisfies "bad" do throw (IO.userError "disjunction or prerelease")
  let versions := ["v1.0.0", "1.2.3+one", "1.2.3+two", "2.0.0", "bad"]
  unless r.select versions == some "1.2.3+one" && r.select versions false == some "v1.0.0" &&
      r.select ["x", "2.1.0"] == none do throw (IO.userError "candidate order")
  unless (← parseRange "1.2.x" true).satisfies "1.2.0-rc" &&
      !(← parseRange "~1.2.0" true).satisfies "1.2.0-rc" do
    throw (IO.userError "partial / full prerelease lower bound")
  unless Range.valid ">=v0.0.0" == some ">=0.0.0" && Range.valid ">=0.0.0" == some "*" do
    throw (IO.userError "GTE0 is replaced before canonicalization")
  let anyVersion ← parseRange "*"
  let before ← parseRange "1.0.0-rc.0"
  unless anyVersion.intersects before && !before.intersects anyVersion do
    throw (IO.userError "wildcard on right excludes an exact prerelease")
  let some v := Vnpm.SemVer.parse "2.0.0" | throw (IO.userError "version fixture")
  let one ← parseRange "^1.2.0"
  unless one.outside v true && !one.outside v false && one.subset anyVersion &&
      !one.intersects (← parseRange "2.x") && !anyVersion.subset one do
    throw (IO.userError "range boundaries and subsets")
  IO.println "SemVer range expansion, prereleases and min/max selection passed."

end Tests.Range
