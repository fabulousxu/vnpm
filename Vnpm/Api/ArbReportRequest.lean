import Vnpm.Api.ArbReportInventory

namespace Vnpm.Api.ArbReportRequest
open ArbDecision

def address : Tree String String :=
  .ask "configured" (.leaf "auditRegistry") (.leaf "registry")

def send := anyOf [["items"]]
def populate := anyOf [["present"]]

def rules : Json := .obj [
  ("address",address.encode id Json.str), ("send",send.encode id Json.bool),
  ("populate",populate.encode id Json.bool), ("path",.str Audit.Bulk.endpoint),
  ("method",.str "POST"), ("gzip",.bool true), ("request",.str "auditReport:getReport"),
  ("init",.str "auditReport:init"), ("scope",.str "audit"), ("body",.str "bulk request"),
  ("failure",.str "audit error"), ("received",.str "audit report")]

def plan : Json → Result
  | .null => .ok rules
  | _ => .error invalid

end Vnpm.Api.ArbReportRequest
