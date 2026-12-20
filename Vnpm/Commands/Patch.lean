import Vnpm.Commands.PatchCatalog

namespace Vnpm.PatchCommand

open CLI Vnpm.Runtime

def run (loaded : Loaded) (doc : CommandDoc) (args : List String) : IO Result := do
  match args with
  | "ls" :: _ => list loaded
  | ["rm",arg] => rm loaded doc arg
  | [] | "rm" :: _ => return usageError loaded.config doc
  | _ => return commandError loaded.config "ENOTSUP" "vnpm does not yet edit patch files"

end Vnpm.PatchCommand
