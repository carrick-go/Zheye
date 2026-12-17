// No TeX execution, embedded HTML, or network resources.
function makeWeb(source, images) {
  const renderer=markdownit({html:false, breaks:true, linkify:true, xhtmlOut:true})
  renderer.linkify.set({fuzzyLink:false, fuzzyEmail:false})
  const esc=renderer.utils.escapeHtml
  let n=0
  renderer.renderer.rules.heading_open=(tokens,i,opts,env,self)=>{
    tokens[i].attrSet('id','s'+(++n))
    return self.renderToken(tokens,i,opts)
  }
  renderer.renderer.rules.image=(tokens,i)=>{
    const t=tokens[i], key=t.attrGet('src')||'', alt=esc(t.content||'图片')
    if(Object.prototype.hasOwnProperty.call(images,key))return '<img src="'+esc(images[key])+'" alt="'+alt+'" />'
    return '<span>〔图片 · '+alt+'〕</span>'
  }
  renderer.renderer.rules.link_open=(tokens,i,opts,env,self)=>{
    if(!/^(https?:|mailto:|#)/i.test(tokens[i].attrGet('href')||''))tokens[i].attrSet('href','#')
    return self.renderToken(tokens,i,opts)
  }
  return renderer.render(source)
}
function exportMarkup(source, kind) {
  const tex=kind==='tex', out=[]
  const esc=x=>tex?x.replace(/[\\{}%&#$^_~]/g,c=>({'\\':'\\textbackslash{}','^':'\\textasciicircum{}','~':'\\textasciitilde{}'}[c]||'\\'+c)):
    x.replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/\|/g,'&#124;')
  const levels=['','section','subsection','subsubsection','paragraph','subparagraph','subparagraph']
  if(tex)out.push('% 建议使用 XeLaTeX 编译','\\documentclass[UTF8]{ctexart}','\\usepackage{hyperref}','\\usepackage[normalem]{ulem}','\\begin{document}','')
  function styled(r) {
    let t=esc(r.text).replace(/\u2028/g,tex?'\\\\\n':'<br />')
    if(r.image!=null)t=tex?'〔图片 · '+t+'〕':'[[File:'+esc(r.image)+'|'+t+']]'
    if(r.code)t=tex?'\\texttt{'+t+'}':'<code>'+t+'</code>'
    if(r.bold)t=tex?'\\textbf{'+t+'}':"'''"+t+"'''"
    if(r.italic)t=tex?'\\emph{'+t+'}':"''"+t+"''"
    if(r.strike)t=tex?'\\sout{'+t+'}':'<s>'+t+'</s>'
    if(r.href && /^https?:\/\//.test(r.href))t=tex?'\\href{'+esc(r.href)+'}{'+t+'}':'['+esc(r.href)+' '+t+']'
    return t
  }
  const blocks=JSON.parse(readMarkdown(source))
  let list='',row=[]
  for(let i=0;i<blocks.length;i++){
    let b=blocks[i],body=b.runs.map(styled).join('')
    const listType=b.marker?(/^[0-9]/.test(b.marker)?'enumerate':'itemize'):''
    if(list && list!==listType) {if(tex)out.push('\\end{'+list+'}');out.push('');list=''}
    if(b.type==='cell'){
      if(!b.row && !b.col)out.push(tex?'\\begin{tabular}{'+'l'.repeat(b.cols)+'}':'{| class="wikitable"')
      row.push(body)
      if(b.col===b.cols-1){
        const mark=b.header?'!':'|'
        if(!tex && b.row)out.push('|-')
        out.push(tex?row.join(' & ')+' \\\\':mark+' '+row.join(' '+mark+mark+' '))
        if(tex && b.header)out.push('\\hline')
        row=[]
        if(blocks[i+1]?.type!=='cell'||!blocks[i+1].row)out.push(tex?'\\end{tabular}':'|}','')
      }
    }else if(b.type==='code'){
      const code=b.runs[0].text.replace(/\u2028/g,'\n')
      out.push(tex?'\\begin{verbatim}':'<pre>',tex?code.replace(/\\end\{verbatim\}/g,'\\end {verbatim}'):esc(code),tex?'\\end{verbatim}':'</pre>','')
    }else if(b.heading){
      const eq='='.repeat(b.heading)
      out.push(tex?'\\'+levels[b.heading]+'{'+body+'}':eq+' '+body+' '+eq,'')
    }else if(b.type==='hr'){
      out.push(tex?'\\noindent\\rule{\\linewidth}{0.4pt}':'----','')
    }else if(listType){
      if(!list && tex)out.push('\\begin{'+listType+'}')
      list=listType
      const prefix=b.done!=null?(b.done?'[x] ':'[ ] '):''
      out.push((tex?'\\item '+(prefix?'{}':''):(list==='enumerate'?'#':'*').repeat(Math.max(1,b.indent))+' ')+prefix+body)
    }else if(b.quote){
      if(tex)out.push('\\begin{quote}',body,'\\end{quote}','')
      else out.push(':'+body,'')
    }else out.push(body,'')
  }
  if(tex&&list)out.push('\\end{'+list+'}')
  if(tex)out.push('\\end{document}')
  return out.join('\n')+'\n'
}
function importMarkup(source,kind) {
  let tex=kind==='tex'
  if(tex)source=source.split('\\begin{document}').pop().split('\\end{document}')[0]
  let output=[],code=false,quote=false,lists=[],table=false,header=false
  const levels=['','section','subsection','subsubsection','paragraph','subparagraph']
  const inline=s=>{
    if(tex){
      s=s.replace(/\\href\{([^{}]*)\}\{([^{}]*)\}/g,'[$2]($1)').replace(/\\url\{([^{}]*)\}/g,'<$1>')
      for(let i=0;i<4;i++)s=s.replace(/\\(textbf|emph|textit|texttt|sout)\{([^{}]*)\}/g,(_,f,t)=>{
        let key={textbf:'**',emph:'*',textit:'*',texttt:'`',sout:'~~'}[f];return key+t+key
      })
      return s.replace(/\\textbackslash\{\}/g,'\\').replace(/\\textasciitilde\{\}/g,'~').replace(/\\textasciicircum\{\}/g,'^').replace(/\\([#_%&{}$])/g,'$1').replace(/\\\\$/,'  ')
    }
    return s.replace(/\[\[File:([^\]|]+)\|([^\]]*)\]\]/gi,'![$2]($1)').replace(/\[\[([^\]|]+)(?:\|([^\]]+))?\]\]/g,(_,link,label)=>'['+(label||link)+']('+link.replace(/ /g,'_')+')')
      .replace(/\[(https?:\/\/[^\s\]]+)\s+([^\]]*)\]/g,'[$2]($1)').replace(/'''/g,'**').replace(/''/g,'*').replace(/<\/?code>/gi,'`').replace(/<\/?s>/gi,'~~').replace(/<br\s*\/?>/gi,'  \n').replace(/&#124;/g,'\\|').replace(/&lt;/g,'<').replace(/&gt;/g,'>').replace(/&amp;/g,'&')
  }
  for(const line of source.split(/\r?\n/)){
    let s=line.trim(),m
    if(tex?/^\\(?:begin|end)\{(?:verbatim|lstlisting)\}/.test(s):/^<\/?(?:pre|syntaxhighlight)\b/i.test(s)){
      code=!code;output.push('```');continue
    }
    if(code){output.push(tex?line:line.replace(/&lt;/g,'<').replace(/&gt;/g,'>').replace(/&amp;/g,'&'));continue}
    if(tex?/^\\begin\{tabular\}/.test(s):s.startsWith('{|')){table=true;header=false;continue}
    if(table){
      if(tex?s==='\\end{tabular}':s==='|}'){table=false;output.push('');continue}
      if(s==='\\hline'||s==='|-'||!s)continue
      let cells=tex?s.replace(/\\\\$/,'').replace(/\\&/g,'\u0000').split('&').map(t=>t.replace(/\u0000/g,'\\&')):s.slice(1).split(/\|\||!!/)
      output.push('| '+cells.map(t=>inline(t.trim())).join(' | ')+' |')
      if(!header){output.push('| '+'--- | '.repeat(cells.length).trim());header=true}
      continue
    }
    if(tex){
      if(s.startsWith('%') || /^\\(documentclass|usepackage|maketitle|author|date|label|tableofcontents)\b/.test(s))continue
      if((m=s.match(/^\\(begin|end)\{(itemize|enumerate|quote)\}/))){
        if(m[2]==='quote')quote=m[1]==='begin'
        else if(m[1]==='begin')lists.push(m[2])
        else lists.pop()
        continue
      }
      if((m=s.match(/^\\(title|chapter|(?:sub){0,2}section|(?:sub)?paragraph)\*?\{(.*)\}$/)))s='#'.repeat(Math.max(1,levels.indexOf(m[1])))+' '+m[2]
      else if(s.startsWith('\\item'))s='  '.repeat(Math.max(0,lists.length-1))+(lists[lists.length-1]==='enumerate'?'1. ':'- ')+s.replace(/^\\item\s*(?:\{\})?/,'')
      else if(s.startsWith('\\noindent\\rule'))s='---'
      if(quote)s='> '+s
    }else{
      if((m=s.match(/^(={1,6})\s*(.*?)\s*\1$/)))s='#'.repeat(m[1].length)+' '+m[2]
      else if((m=s.match(/^([*#]+)\s*(.+)$/)))s='  '.repeat(Math.max(0,m[1].length-1))+(m[1].endsWith('#')?'1. ':'- ')+m[2]
      else if(s.startsWith(':'))s='> '+s.slice(1).trim()
      else if(/^----+$/.test(s))s='---'
    }
    output.push(inline(s))
  }
  return output.join('\n').trim()+'\n'
}
