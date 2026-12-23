import Vnpm.Api.ArbDecision

namespace Vnpm.Api.ArbLink
open ArbDecision

def valid := anyOf [["real"],["target","path"]]
def origin : Tree String String :=
  .ask "root" (.leaf "root") (.ask "parent" (.leaf "parent") (
    .ask "fs" (.leaf "fs") (.ask "target" (.leaf "target") (.leaf "none"))))
def initial : Tree String String :=
  .ask "given" (.leaf "given") (.ask "root" (.leaf "root") (.leaf "new"))
def update : Tree String String :=
  .ask "same" (.leaf "keep") (.ask "next"
    (.ask "located" (.leaf "move") (.leaf "pending")) (.leaf "remove"))
def unlink := anyOf [["current","incoming"]]
def resolved := anyOf [["path","real"]]
def forward := anyOf [["target","rules"]]
def visit : Tree String String :=
  .ask "match" (.leaf "apply") (.ask "target" (.leaf "push") (.leaf "skip"))

def rules : Json := .obj [
  ("valid",valid.encode id Json.bool), ("origin",origin.encode id Json.str),
  ("initial",initial.encode id Json.str), ("update",update.encode id Json.str),
  ("unlink",unlink.encode id Json.bool), ("resolved",resolved.encode id Json.bool),
  ("forward",forward.encode id Json.bool), ("visit",visit.encode id Json.str),
  ("missing",.str "must provide realpath for Link node"), ("scheme",.str "file:")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbLink
