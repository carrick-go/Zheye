// Untrusted Markdown is parsed into data only. No DOM, HTML execution, or I/O.
const md = markdownit({html:false, linkify:true, typographer:false, breaks:true});
md.linkify.set({fuzzyLink:false, fuzzyEmail:false});
function readMarkdown(source) {
  const output=[], lists=[];
  let heading=0, quote=0, pending=null, table=null, row=-1, col=0, alignment='', header=false;
  // Token maps are in source lines. JS and NSTextStorage both count UTF-16
  // units, so keep the exact source position even after folding and styling.
  let line=0, start=0;
  const newline=/\r\n?|\n/g;
  function taskOffset(token) {
    while (line<token.map[0]) {
      if (!newline.exec(source)) return null;
      start=newline.lastIndex;
      line++;
    }
    const bracket=source.indexOf('[',start);
    if (bracket<0 || source.slice(bracket,bracket+3)!==token.content.slice(0,3)
        || /[\r\n]/.test(source.slice(start,bracket))) return null;
    return bracket+1;
  }
  function spans(children) {
    let strong=0, em=0, strike=0, url='';
    const result=[];
    for (const s of children || []) {
      switch(s.type) {
        case 'strong_open': strong++; continue;
        case 'strong_close': strong--; continue;
        case 'em_open': em++; continue;
        case 'em_close': em--; continue;
        case 's_open': strike++; continue;
        case 's_close': strike--; continue;
        case 'link_open': url=s.attrGet('href') || ''; continue;
        case 'link_close': url=''; continue;
      }
      const t={text:s.content || ''};
      if (s.type==='softbreak' || s.type==='hardbreak') t.text='\u2028';
      if (s.type==='code_inline') t.code=true;
      if (s.type==='image') {
        t.image=s.attrGet('src') || '';
        t.text=s.content || '图片';
        const width=/^width=(\d{1,5})$/.exec(s.attrGet('title') || '');
        if(width) t.displayWidth=Number(width[1]);
      }
      if (strong) t.bold=true;
      if (em) t.italic=true;
      if (strike) t.strike=true;
      if (url) t.href=url;
      if (t.text) result.push(t);
    }
    return result;
  }
  for (const s of md.parse(source,{})) {
    switch (s.type) {
      case 'heading_open': heading=Number(s.tag.slice(1)); break;
      case 'heading_close': heading=0; break;
      case 'blockquote_open': quote++; break;
      case 'blockquote_close': quote--; break;
      case 'bullet_list_open': lists.push(null); break;
      case 'ordered_list_open': lists.push(Number(s.attrGet('start') || 1)); break;
      case 'ordered_list_close': case 'bullet_list_close': lists.pop(); break;
      case 'list_item_open':
        pending=lists[lists.length-1]===null ? '•' : String(lists[lists.length-1]++)+'.';
        break;
      case 'list_item_close': pending=null; break;
      case 'table_open': table={line:s.map[0], cells:[]}; row=-1; break;
      case 'tr_open': row++; col=0; table.line=s.map[0]; break;
      case 'th_open': case 'td_open':
        header=s.type==='th_open';
        alignment=(s.attrGet('style') || '').split(':')[1] || ''; break;
      case 'th_close': case 'td_close': col++; break;
      case 'table_close':
        for (const cell of table.cells) cell.cols=col;
        table=null; break;
      case 'hr': case 'fence': case 'code_block': case 'inline': {
        const b={
          line: table ? table.line : s.map[0],
          type: s.type==='inline' ? 'text' : (s.type==='hr' ? 'hr':'code'),
          heading, quote, indent:lists.length, marker:pending || '',
          runs:s.type==='inline' ? spans(s.children) : [{text:s.content.replace(/\n$/,'').replace(/\n/g,'\u2028')}]
        };
        if (table) {
          Object.assign(b,{type:'cell',row,col,alignment,header});
          table.cells.push(b);
        }
        if (pending && b.type==='text' && !heading && b.runs[0]
            && /^\[[ xX]\](?:[ \t]|$)/.test(s.content)
            && b.runs[0].text.startsWith(s.content.slice(0,3))) {
          const at=taskOffset(s);
          if (at!==null) {
            b.taskOffset=at;
            b.done=source[at]!==' ';
            b.marker=b.done?'☑':'☐';
            b.runs[0].text=b.runs[0].text.slice(4);
          }
        }
        pending=null;
        output.push(b);
        break;
      }
    }
  }
  return JSON.stringify(output);
}
