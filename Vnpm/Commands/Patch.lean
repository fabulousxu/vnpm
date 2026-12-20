import Vnpm.Commands.PatchCommit

namespace Vnpm.PatchCommand

open CLI Vnpm.Runtime

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  match args with
  | "ls" :: _ => list loaded
  | ["rm",arg] => rm loaded doc arg
  | ["add",arg] => add loaded arg
  | ["commit",arg] => commit loaded doc arg
  | ["update",_] => return commandError loaded.config "ENOTSUP" "vnpm does not yet rebase patches"
  | "add" :: _ | "commit" :: _ | "rm" :: _ | "update" :: _ => return usageError loaded.config doc
  | [arg] => add loaded arg
  | _ => return usageError loaded.config doc

end Vnpm.PatchCommand
