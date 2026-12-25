import json,re,subprocess,hashlib,os
B=os.path.dirname(os.path.abspath(__file__))
R={'anthropics/skills':'skills-anthropics','vercel-labs/agent-skills':'agent-skills-vercel-labs','obra/superpowers':'superpowers-obra'}
# repo, dir, tags, agents, favorite, zh description
A,V,O='anthropics/skills','vercel-labs/agent-skills','obra/superpowers'
L=[
(A,'frontend-design',['design'],'ccxg',1,'为新建或改版界面提供独特而有意图的视觉设计指导，帮助确定审美方向、字体排版，避免千篇一律的默认样式。'),
(A,'webapp-testing',['testing'],'ccx',1,'使用 Playwright 与本地 Web 应用交互并进行测试的工具包。支持验证前端功能、调试界面行为、截取浏览器截图以及查看浏览器日志。'),
(A,'mcp-builder',['agents'],'cc',0,'创建高质量 MCP 服务器的指南，让大模型通过设计良好的工具与外部服务交互，支持 Python 与 TypeScript。'),
(A,'skill-creator',['agents'],'ccxg',0,'创建新的 Skill，修改和改进已有 Skill，并衡量 Skill 的实际表现。'),
(A,'canvas-design',['design'],'c',0,'运用设计理念创作精美的 PNG 和 PDF 视觉作品，适合海报、插画等静态设计。'),
(A,'doc-coauthoring',['writing'],'cx',0,'引导用户按结构化流程协作撰写文档，适用于提案、技术规格和决策文档。'),
(V,'react-best-practices',['frontend'],'ccxg',1,'来自 Vercel 工程团队的 React 与 Next.js 性能优化指南，适用于编写、审查和重构代码。'),
(V,'web-design-guidelines',['design','frontend'],'ccx',0,'按照 Web 界面规范审查 UI 代码，检查可访问性、交互体验和设计质量。'),
(V,'composition-patterns',['frontend'],'cx',0,'可扩展的 React 组合模式，适合重构布尔属性过多的组件，或设计可复用的 API。'),
(O,'brainstorming',['planning'],'ccxg',0,'在任何创造性工作之前使用：创建功能、构建组件、调整行为，或规划任何新事物。'),
(O,'systematic-debugging',['testing'],'ccxg',1,'遇到 Bug、测试失败或异常行为时，在提出修复方案之前使用。'),
(O,'test-driven-development',['testing'],'ccx',0,'在实现任何功能或修复 Bug 时使用，先写测试，再写实现代码。'),
(O,'writing-plans',['planning','writing'],'cx',0,'当你已有多步骤任务的规格或需求时，在动手写代码之前使用。'),
]
def fm(t):
    b=t.split('---',2)[1]
    n=re.search(r'^name:\s*(.+)$',b,re.M).group(1).strip()
    m=re.search(r'^description:\s*(.*(?:\n[ \t]+.*)*)',b,re.M).group(1)
    return n,' '.join(m.split()).strip('"')
out=[]
for i,(r,d,tags,ag,fav,zh) in enumerate(L):
    p=f'{B}/{R[r]}/skills/{d}'
    t=open(p+'/SKILL.md').read().replace('abslutely','absolutely'); n,desc=fm(t)
    fs=[os.path.join(a,f) for a,_,ff in os.walk(p) for f in ff]
    out.append(dict(repo=r,path=f'skills/{d}',name=n,description=desc,zh=zh,tags=tags,agents=ag,favorite=bool(fav),
      doc=t,files=sorted(os.path.relpath(f,p) for f in fs),bytes=sum(map(os.path.getsize,fs)),
      hash=hashlib.sha256((r+d).encode()).hexdigest(),
      revision=subprocess.check_output(['git','-C',f'{B}/{R[r]}','rev-parse','HEAD'],text=True).strip(),
      update=d in('mcp-builder','web-design-guidelines','brainstorming')))
cand=[]
for d in ['algorithmic-art','brand-guidelines','canvas-design','frontend-design','internal-comms','mcp-builder','slack-gif-creator','theme-factory','web-artifacts-builder']:
    n,desc=fm(open(f'{B}/skills-anthropics/skills/{d}/SKILL.md').read()); cand.append(dict(name=n,description=desc,path='skills/'+d))
json.dump(dict(skills=out,candidates=cand,zhDoc=open(B+'/zh_doc.md').read()),open(B+'/library.json','w'),ensure_ascii=False)
for s in out: print(s['name'],len(s['files']),s['bytes'],'|',s['description'][:70])
for c in cand: print(' c',c['name'],'|',c['description'][:60])
