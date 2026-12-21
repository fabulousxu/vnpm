import Vnpm.Install.Builtin
import Vnpm.Runtime.Transaction
import Vnpm.Runtime.Write
import Vnpm.CLI.PackageError

namespace Vnpm.Runtime.Builtin

open CLI Config Graph Install.Builtin System

private def unsafeTarget (cfg : Layers) : Result :=
  commandError cfg "EINSTALL" "Refusing to write builtin npmrc through an unsafe installation path"

/-- Called after the final install hooks, like reify-finish.js. For an
    existing file, preserve its mode and check the contents before updating.
    A new file is opened exclusively. Assumes no concurrent path replacement. -/
def preserve (cfg : Layers) (tree : Tree) (plan : Install.Diff.Plan) (allowed : List String) :
    IO (Option Result) := do
  let some data := payload cfg tree plan | return none
  let root := tree.opts.root
  let base := Path.parent root
  let path : FilePath := FilePath.mk root / slot
  let missing := PackageError.missing cfg (path / "npmrc").toString false
  try
    Transaction.requireRoot root
    unless ← Transaction.parents root slot do return some missing
    let some kind ← Transaction.kind path | return some missing
    unless kind == .dir || kind == .symlink do return some (unsafeTarget cfg)
    let owner ← IO.FS.realPath path
    let some dst := target? base tree owner.toString allowed | return some (unsafeTarget cfg)
    Transaction.requireRoot owner
    let dest := FilePath.mk dst
    match ← dest.symlinkMetadata.toBaseIO with
    | .error (.noFileOrDirectory ..) =>
      let out ← IO.FS.Handle.mk dest .writeNew
      out.putStr data
      out.flush
    | .ok st =>
      if st.type != .file || st.numLinks != 1 then return some (unsafeTarget cfg)
      let old ← IO.FS.readFile dest
      updateFile dest old data
    | .error err => throw err
    return none
  catch err => return some (commandError cfg "EINSTALL" err.toString)

end Vnpm.Runtime.Builtin
