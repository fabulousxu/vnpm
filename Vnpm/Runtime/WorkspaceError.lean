import Vnpm.Config.Workspaces

namespace Vnpm.Runtime

/-- A configuration failure occurs before the usual CLI error formatter
    exists. Preserve the OS status separately from the cause. -/
structure LoadFailure where
  message : String
  status : UInt32 := 1
  deriving Repr, BEq

def LoadFailure.result (issue : LoadFailure) : CLI.Result :=
  { CLI.Result.configError issue.message with exitCode := issue.status }

inductive WorkspaceError where
  | config (message : String)
  | duplicate (message : String)
  | invalidManifest (path message : String)
  | invalidContent (path message : String)
  | directory (path : String)
  | io (message : String)
  | noneFound (message : String)
  deriving Repr, BEq

namespace WorkspaceError

def directoryMessage : String :=
  "Could not read package.json: Error: EISDIR: illegal operation on a directory, read"

def code : WorkspaceError → String
  | .config msg => Workspaces.configCode msg
  | .duplicate _ => "EDUPLICATEWORKSPACE"
  | .invalidManifest .. => "EJSONPARSE"
  | .directory .. => "EISDIR"
  | _ => ""

def message : WorkspaceError → String
  | .config msg | .duplicate msg | .io msg | .noneFound msg
  | .invalidManifest _ msg | .invalidContent _ msg => msg
  | .directory _ => directoryMessage

def startup : WorkspaceError → LoadFailure
  | .invalidManifest .. => {message := "call config.load() before reading values"}
  | .directory _ => ⟨directoryMessage,235⟩
  | issue => {message := issue.message}

end WorkspaceError
end Vnpm.Runtime
