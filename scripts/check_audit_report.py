"""Arborist report metadata and all four npm-audit-report output modes."""
from itertools import product
import json
from check_data import check_values


def check_audit_report(npm,env,binary):
    levels=("info","low","moderate","high","critical")
    choices=(True,False,{"name":"a","version":"1.1.0","isSemVerMajor":False},
             {"name":"a","version":"2.0.0","isSemVerMajor":True})
    flags=[dict(zip(("dev","optional","peer","devOptional"),opts)) for opts in product((True,False),repeat=4)]
    def row(name,sev="high",fix=True,via=None,effects=None,blocked=False):
        record={"name":name,"severity":sev,"isDirect":name=="a",
                "via":via if via is not None else [{"source":123,"title":"Example "+name,"url":"https://example.invalid/issue"}],
                "effects":effects or [],"range":"<=1.0.0","nodes":["node_modules/"+name],"fixAvailable":fix}
        if blocked:
            record["fixBlockedByReleaseAge"]={"version":"1.0.1","before":"2024-09-12T00:00:00.000Z"}
        return record
    def case(findings,flags=flags):
        return json.dumps({"findings":findings,"flags":flags},separators=(",",":"))
    cases=[case([]),case([],[]),case([],[{}])]
    cases.extend(case([],flags[:count]) for count in range(len(flags)+1))
    for severity,fix in product(levels,choices):
        cases.append(case([row("@scope/a",severity,fix,blocked=fix is True)]))
        cases.append(case([row("b",severity,fix),row("a",severity,fix)]))
    for a,b,fa,fb in product(levels,levels,choices,choices):
        cases.append(case([row("b",b,fb),row("a",a,fa)]))
    for x,y,z in product(choices,repeat=3):
        cases.append(case([row("a","high",x,effects=["b","c"]),row("b","critical",y,["a","c"],["c"]),
                           row("c","moderate",z,["b","a"],["b","a"])]))
    for names in (["B","c","a"],["b","a","c"],["@s/demo","test","a"],["10","a","2"]):
        a,b,c=names
        for severity in levels:
            cases.append(case([row(c,severity,via=[a],effects=[a]),
                row(b,"critical",False,effects=[a,c]),row(a,"low",via=[b,{"title":"Two\nlines","url":"-"}],effects=[c])]))
    check_values(npm,env,binary,"auditReport",cases,r"""
      const report = require('npm-audit-report')
      const ArboristReport = require('./workspaces/arborist/lib/audit-report.js')
      const {Chalk} = require('chalk')
      const choices = ['','info','low','moderate','high','critical','none']
      console.log(JSON.stringify(inputs.map(raw => {
        const {flags,findings} = JSON.parse(raw)
        const input = {auditReportVersion:2,size:findings.length,tree:{inventory:new Map(flags.entries())},
          entries:()=>findings.map(row=>[row.name,{...row,toJSON:()=>row}])}
        const data = ArboristReport.prototype.toJSON.call(input)
        const codes = choices.map(auditLevel=>report(data,{reporter:'quiet',auditLevel}).exitCode)
        const modes = [0,1].flatMap(level=>['detail','install','json','quiet'].map(reporter=>{
          try {
            return report(data,{reporter,chalk:new Chalk({level})}).report
          } catch (e) {
            if (e.message!=='undefined is not iterable (cannot read property Symbol(Symbol.iterator))') throw e
            return [e.message]
          }
        }))
        return [codes,modes]
      })))
    """,deny_tcp=True)
