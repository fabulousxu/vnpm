import Vnpm.Lifecycle.Environment

namespace Vnpm.Lifecycle

def quoteArg (s : String) : String := Id.run do
  if s.isEmpty then return "''"
  if !s.toList.any (fun c => "\t\n\r \"#$&'()*;<>?\\`|~".contains c) then return s
  let quoted := "'" ++ (s.replace "'" "'\\''") ++ "'"
  let quoted := if quoted.startsWith "''" then (quoted.drop 2).toString else quoted
  return quoted.replace "\\'''" "\\'"

def Invocation.command (inv : Invocation) : String :=
  String.intercalate " " (inv.script :: inv.args.map quoteArg)

end Vnpm.Lifecycle
