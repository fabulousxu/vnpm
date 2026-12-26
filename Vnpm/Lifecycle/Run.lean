import Vnpm.Package.Normalize
import Vnpm.Package.Manifest

namespace Vnpm.Lifecycle.Run

abbrev Scripts := List (String × String)

def entries (pkg : Json) : Scripts :=
  (Package.Update.entries (pkg.get "scripts")).filterMap fun (name, val) =>
    val.string?.map (name, ·)

structure Step where
  event : String
  script : String
  args : List String := []
  restart : Bool := false
  deriving BEq, Repr

def restartScript := "npm stop --if-present && npm start"

def primary (scripts : Scripts) (event : String) (args : List String) (windowsShell := false) : Option Step :=
  let cmd := scripts.lookup event
  if (cmd.getD "").isEmpty && event == "restart" then some ⟨event,restartScript,args,true⟩
  else if (cmd.getD "").isEmpty && event == "env" then
    some ⟨event,if windowsShell then "SET" else "env",args,false⟩
  else cmd.map (fun text => ⟨event,text,args,false⟩)

def hook (scripts : Scripts) (event : String) : List Step :=
  let cmd := (scripts.lookup event).getD ""
  if cmd.isEmpty then [] else [{event, script := cmd}]

def around (scripts : Scripts) (main : Step) (ignore : Bool) : List Step :=
  if ignore then [main]
  else hook scripts ("pre" ++ main.event) ++ [main] ++ hook scripts ("post" ++ main.event)

/-- none denotes an unsatisfied request. Only the main event receives
    positional arguments. An empty but explicitly declared script is present. -/
def plan (scripts : Scripts) (event : String) (args : List String) (ignore ifPresent : Bool)
    (windowsShell := false) :
    Option (List Step) :=
  match primary scripts event args windowsShell with
  | none => if ifPresent then some [] else none
  | some main => some (around scripts main ignore)

end Vnpm.Lifecycle.Run
