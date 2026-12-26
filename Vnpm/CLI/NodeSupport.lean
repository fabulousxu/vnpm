import Vnpm.SemVer.RangeParse
import Vnpm.CLI.Result

namespace Vnpm.CLI.NodeSupport

/-- package.json engines.node in the pinned npm source. -/
def engines := "^22.22.2 || ^24.15.0 || >=26.0.0"

def supported (version : String) : Bool :=
  (SemVer.Range.parse engines false true).any (·.satisfies version)

/-- Only echo a parsed version. An absent or malformed Node probe must
    not be mistaken for a version or copied into terminal diagnostics. -/
def warning (version : String) : Option String := do
  guard (version == version.trimAscii.toString && (SemVer.parse version).isSome && !supported version)
  return "npm v" ++ npmVersion ++ " does not support Node.js " ++ version ++
    ". This version of npm supports the following node versions: `" ++ engines ++
    "`. You can find the latest version at https://nodejs.org/."

end Vnpm.CLI.NodeSupport
