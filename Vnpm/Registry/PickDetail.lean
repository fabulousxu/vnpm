import Vnpm.Registry.Pick

namespace Vnpm.Registry.Pick

/-- Only retain the fields printed by npm-pick-manifest. In particular,
    do not retain manifest contents, tarball URLs or HTTP headers. -/
structure Detail where
  name : String
  kind : String
  wanted : String
  versions : List String
  before : Option Int
  tags : Option Json
  defaultTag : String

def detail (doc : Json) (opts : Options) (e : Error) : Option Detail := do
  let kind ← e.kind
  let wanted ← e.wanted
  return {
    name := (doc.get? "name" >>= Json.string?).getD "Error", kind, wanted
    versions := (doc.get "versions").fields.map Prod.fst, before := opts.before
    tags := doc.get? "dist-tags", defaultTag := opts.defaultTag }

end Vnpm.Registry.Pick
