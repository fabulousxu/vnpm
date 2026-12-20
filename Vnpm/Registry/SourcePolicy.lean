import Vnpm.Config.Redact
import Vnpm.Package.Spec
import Vnpm.Config.Layers

namespace Vnpm.Registry.SourcePolicy

def kind (spec : Package.Spec.Result) : String :=
  if spec.registry then "registry" else spec.type

def allowed (policy : String) (root : Bool) : Bool :=
  policy == "all" || (policy != "none" && root)

structure Denial where
  code : String
  summary : String
  detail : String
  deriving Repr, BEq

def check (cfg : Config.Layers) (spec : Package.Spec.Result) (root := false) : Option Denial :=
  let source := kind spec
  let policy := cfg.string ("allow-" ++ source) "all"
  if allowed policy root then none else
    let which := if policy == "root" then " non-root" else ""
    let summary := s!"Fetching{which} packages of type \"{source}\" have been disabled"
    let detail := if source == "git" || source == "remote" then
        "Refusing to fetch \"" ++ Config.redact spec.format ++ "\""
      else ""
    some ⟨"EALLOW" ++ source.toUpper, summary, detail⟩

end Vnpm.Registry.SourcePolicy
