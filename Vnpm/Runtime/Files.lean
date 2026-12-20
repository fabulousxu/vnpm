namespace Vnpm.Runtime

def isFile (path : String) : IO Bool := do
  match ← (System.FilePath.mk path).metadata.toBaseIO with
  | .ok info => return info.type == .file
  | .error _ => return false

end Vnpm.Runtime
