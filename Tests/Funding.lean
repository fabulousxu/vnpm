import Vnpm.Commands.Fund

namespace Tests.Funding

open Vnpm Graph Graph.Funding

def run : IO Unit := do
  -- workspaces/libnpmfund/test: normalizeFunding, isValidFunding and duplicate tracking.
  let raw := Json.arr [.str "bad", .str "https://fund.test/p", .obj [("url", .str "file:/p")]]
  let good := Json.obj [("url", .str "https://fund.test/p")]
  unless !valid raw && sources raw == [good] && Fund.choose (sources raw) none == some good &&
      (Fund.choose (sources raw) (some 2)).isNone do
    throw (IO.userError "funding source selection")
  let pkg := Json.obj [("name", .str "p"), ("version", .str "1.0.0"), ("funding", good)]
  let some tracked := Progress.track {} pkg | throw (IO.userError "first funding visit")
  unless tracked.count == 1 && (tracked.track pkg).isNone do throw (IO.userError "funding identity")
  let url := "https://fund.test/a b/?x=1&y=2#part"
  unless Vnpm.Runtime.encodeURL url == "https://fund.test/a%20b/?x=1&y=2#part" do
    throw (IO.userError "funding URI encoding")
  let dist := Json.obj [("shasum", .str "deadbeef")]
  unless Registry.Manifest.integrity dist == some "sha1-3q2+7w==" &&
      Registry.Manifest.integrity (dist.set "integrity" (.str "sha512-YWJj")) == some "sha512-YWJj" &&
      (Registry.Manifest.integrity (dist.set "integrity" (.str "malformed"))).isNone do
    throw (IO.userError "registry integrity precedence")
  IO.println "Funding normalization, source choice and duplicate package tracking passed."

end Tests.Funding
