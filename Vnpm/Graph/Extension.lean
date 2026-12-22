import Vnpm.Config.Paths
import Vnpm.Lockfile.Load

namespace Vnpm.Graph.Extension

open Config

/-- Carried only by graph loads that permit executing project code. -/
structure Host where
  executable : String
  silly : Bool := false
  deriving Repr

structure Settings where
  ignore : Bool := false
  file : String := ""
  deriving Repr

def effect : String × Value → Option Bool
  | ("ignore-extension", .flag value) => some value
  | ("ignore-scripts", .flag true) => some true
  | _ => none

/-- Config flattening is order-sensitive. A later explicit
    --no-ignore-extension can override an earlier --ignore-scripts. -/
def ignored (cfg : Layers) : Bool :=
  (priority.findSome? fun source => (cfg.atSource source).bindings.findSome? effect).getD false

def settings (cfg : Layers) : Settings :=
  ⟨ignored cfg, cfg.string "extension-file"⟩

/-- The lockfile records the format and bytes without the local filename. -/
def header (format : String) : ByteArray :=
  ("npm-extension:v1:" ++ format ++ "\n").toUTF8

def payload (format : String) (bytes : ByteArray) : ByteArray := header format ++ bytes

inductive Discovery
  | disabled
  | defaults
  | explicit (path : String)
  deriving BEq, Repr

def invalid (path detail : String) : Lockfile.Error :=
  ⟨"ENPMEXTENSIONPATH", "extension-file \"" ++ path ++ "\" " ++ detail⟩

def plan (root : String) (opts : Settings) : Except Lockfile.Error Discovery :=
  let path := Path.absolute root opts.file
  if opts.ignore then .ok .disabled
  else if opts.file.isEmpty then .ok .defaults
  else if path == root || path.startsWith (root ++ "/") then
    if path.endsWith ".mjs" || path.endsWith ".cjs" then .ok (.explicit path)
    else .error (invalid opts.file "must use a .mjs or .cjs extension")
  else .error (invalid opts.file "must resolve inside the project root")

def choose (root : String) (esm cjs : Bool) : Except Lockfile.Error (Option String) :=
  if esm && cjs then
    .error ⟨"ENPMEXTENSIONDUP", "found both .npm-extension.mjs and .npm-extension.cjs; keep only one"⟩
  else if esm then .ok (some (Path.absolute root ".npm-extension.mjs"))
  else if cjs then .ok (some (Path.absolute root ".npm-extension.cjs"))
  else .ok none

end Vnpm.Graph.Extension
