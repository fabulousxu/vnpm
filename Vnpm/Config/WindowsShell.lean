import Vnpm.Config.Input

namespace Vnpm.Config

/-- The exact, case-sensitive MSYSTEM values supported by lib/utils/is-windows.js. -/
def isGitBashMsystem (value : String) : Bool :=
  ["MINGW32", "MINGW64", "UCRT64", "CLANG32", "CLANG64", "CLANGARM64"].contains value

/-- Node looks up environment variable names case-insensitively on Windows.
    The value of TERM or MSYSTEM still has to match exactly. -/
def isWindowsShell (windows : Bool) (env : Environment) : Bool :=
  let read := fun key => (env.find? (fun p => p.1.toLower == key)).map Prod.snd
  windows && !isGitBashMsystem ((read "msystem").getD "") && read "term" != some "cygwin"

end Vnpm.Config
