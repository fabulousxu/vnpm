import Vnpm.Commands.Pkg

namespace Tests.Pkg

open Vnpm

def run : IO Unit := do
  let raw := "\uFEFF{\"name\":\"demo\",\"fields\":[1,2]}"
  let .ok doc := Package.decode "/example/package.json" raw |
    throw (IO.userError "manifest with BOM")
  unless doc.raw == raw && doc.content.text "name" == "demo" do
    throw (IO.userError "original package contents")
  let .error reason := Package.decode "package.json" "{\n bad}" |
    throw (IO.userError "invalid manifest parsed")
  unless reason.contains "position 3 (line 2 column 2)" do throw (IO.userError "manifest position")
  -- test/lib/commands/pkg.js "single arg", "multiple arg with only one arg existing".
  let .ok fields := Vnpm.Pkg.query doc.content ["name", "unknown"] |
    throw (IO.userError "field query")
  unless Vnpm.Pkg.text fields ["name", "unknown"] none false == "name = 'demo'\n" &&
      Vnpm.Pkg.text fields ["name"] none false == "demo\n" &&
      Vnpm.Pkg.text fields ["name"] (some "child") false == "child demo\n" do
    throw (IO.userError "single / multi-field output")
  IO.println "Manifest source, parse error and workspace query output tests passed."

end Tests.Pkg
