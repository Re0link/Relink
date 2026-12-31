import { zipSync, strToU8 } from 'fflate'

const ns = 'http://schemas.openxmlformats.org'
const office = ns + '/officeDocument/2006/relationships'
const word = ns + '/wordprocessingml/2006/main'
const sheet = ns + '/spreadsheetml/2006/main'
const slide = ns + '/presentationml/2006/main'
const drawing = ns + '/drawingml/2006/main'
const xml = s => s.replaceAll('&','&amp;').replaceAll('<','&lt;').replaceAll('>','&gt;')

function pack(path, kind, main, build) {
  const files = {}
  const types = []
  function put(name, data, type) {
    files[name] = strToU8('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>' + data)
    if (type) types.push(`<Override PartName="/${name}" ContentType="application/vnd.openxmlformats-officedocument.${type}+xml"/>`)
  }
  function rels(name, entries) {
    put(name, `<Relationships xmlns="${ns}/package/2006/relationships">` +
      entries.map(([type,target], i) => `<Relationship Id="rId${i+1}" Type="${office}/${type}" Target="${target}"/>`).join('') + '</Relationships>')
  }
  put(path, main, kind + '.main')
  rels('_rels/.rels', [['officeDocument', path]])
  build?.(put, rels)
  put('[Content_Types].xml', `<Types xmlns="${ns}/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>${types.join('')}</Types>`)
  return zipSync(files)
}

function document(lines) {
  const body = lines.map(line => {
    const heading = /^#{1,3} /.exec(line)?.[0]
    const size = heading ? [0,0,38,31,27][heading.length] : 23
    return `<w:p><w:pPr>${heading ? '<w:keepNext/>' : ''}<w:spacing w:before="${heading ? 240 : 0}" w:after="120" w:line="360" w:lineRule="auto"/></w:pPr><w:r><w:rPr><w:rFonts w:ascii="Calibri" w:eastAsia="Microsoft YaHei"/>${heading ? '<w:b/>' : ''}<w:color w:val="${heading ? '1B559D':'222F42'}"/><w:sz w:val="${size}"/></w:rPr><w:t xml:space="preserve">${xml(line.slice(heading?.length ?? 0))}</w:t></w:r></w:p>`
  }).join('')
  return pack('word/document.xml','wordprocessingml.document',
    `<w:document xmlns:w="${word}"><w:body>${body}<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1280" w:bottom="1280" w:left="1360" w:right="1360" w:header="600" w:footer="600" w:gutter="0"/></w:sectPr></w:body></w:document>`)
}

function spreadsheet(lines) {
  let count = 0, width = 0
  const data = lines.map((line,i) => {
    const row = line.split('\t')
    width = Math.max(width,row.length)
    if (width > 100 || (count += row.length) > 20000) throw Error('sheet')
    const cells = row.map(value => {
      if (value.length > 32767) throw Error('cell')
      if (/^-?(?:0|[1-9]\d*)(?:\.\d+)?$/.test(value) && value.length <= 15) return `<c><v>${value}</v></c>`
      return `<c t="inlineStr"><is><t xml:space="preserve">${xml(value)}</t></is></c>`
    }).join('')
    return `<row r="${i+1}" ht="22" customHeight="1">${cells}</row>`
  }).join('')
  return pack('xl/workbook.xml','spreadsheetml.sheet',
    `<workbook xmlns="${sheet}" xmlns:r="${office}"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>`, (put,rels) => {
      rels('xl/_rels/workbook.xml.rels',[['worksheet','worksheets/sheet1.xml']])
      put('xl/worksheets/sheet1.xml',`<worksheet xmlns="${sheet}"><cols><col min="1" max="${width}" width="22" customWidth="1"/></cols><sheetData>${data}</sheetData></worksheet>`,'spreadsheetml.worksheet')
    })
}

const xmlns = `xmlns:p="${slide}" xmlns:a="${drawing}" xmlns:r="${office}"`
const tree = '<p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr><p:grpSpPr/>'
const colors = {dk1:'182A41',lt1:'FFFFFF',dk2:'1D3D67',lt2:'EDF4FC',accent1:'2361CE',accent2:'008A88',accent3:'7052C4',accent4:'D67135',accent5:'A44588',accent6:'39852F',hlink:'1855CC',folHlink:'7052C4'}
const palette = Object.entries(colors).map(([key,color])=>`<a:${key}><a:srgbClr val="${color}"/></a:${key}>`).join('')
const fonts = ['major','minor'].map(k=>`<a:${k}Font><a:latin typeface="Calibri"/><a:ea typeface="Microsoft YaHei"/><a:cs typeface="Arial"/></a:${k}Font>`).join('')
const fill = '<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>'
const theme = `<a:theme xmlns:a="${drawing}" name="Coast"><a:themeElements><a:clrScheme name="Coast">${palette}</a:clrScheme><a:fontScheme name="Coast">${fonts}</a:fontScheme><a:fmtScheme name="Coast"><a:fillStyleLst>${fill.repeat(3)}</a:fillStyleLst><a:lnStyleLst>${('<a:ln>'+fill+'</a:ln>').repeat(3)}</a:lnStyleLst><a:effectStyleLst>${'<a:effectStyle><a:effectLst/></a:effectStyle>'.repeat(3)}</a:effectStyleLst><a:bgFillStyleLst>${fill.repeat(3)}</a:bgFillStyleLst></a:fmtScheme></a:themeElements></a:theme>`

function box(id,y,h,size,color,lines) {
  const text = lines.map(line=>`<a:p><a:pPr><a:spcAft><a:spcPts val="900"/></a:spcAft></a:pPr><a:r><a:rPr lang="zh-CN" sz="${size}" b="${id === 4 ? 0:1}"><a:solidFill><a:srgbClr val="${color}"/></a:solidFill><a:latin typeface="Calibri"/><a:ea typeface="Microsoft YaHei"/></a:rPr><a:t>${xml(line)}</a:t></a:r></a:p>`).join('')
  return `<p:sp><p:nvSpPr><p:cNvPr id="${id}" name="Text ${id}"/><p:cNvSpPr txBox="1"/><p:nvPr/></p:nvSpPr><p:spPr><a:xfrm><a:off x="850000" y="${y}"/><a:ext cx="10400000" cy="${h}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom><a:noFill/></p:spPr><p:txBody><a:bodyPr><a:normAutofit/></a:bodyPr><a:lstStyle/>${text}</p:txBody></p:sp>`
}

function presentation(text) {
  const pages = text.split(/^---[ \t]*$/m).map(page => page.trim().split('\n').filter(line=>line.trim()))
  if (pages.length > 80 || pages.some(p => !p.length || p[0].length > 60 || p.join('').length > 400 || p.length > 10)) throw Error('slides')
  const ids = pages.map((_,i)=>`<p:sldId id="${256+i}" r:id="rId${i+2}"/>`).join('')
  return pack('ppt/presentation.xml','presentationml.presentation',
    `<p:presentation ${xmlns}><p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst><p:sldIdLst>${ids}</p:sldIdLst><p:sldSz cx="12192000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/></p:presentation>`, (put,rels)=>{
      put('ppt/theme/theme1.xml',theme,'theme')
      put('ppt/slideMasters/slideMaster1.xml',`<p:sldMaster ${xmlns}><p:cSld>${tree}</p:spTree></p:cSld><p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/><p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst></p:sldMaster>`,'presentationml.slideMaster')
      rels('ppt/slideMasters/_rels/slideMaster1.xml.rels',[['slideLayout','../slideLayouts/slideLayout1.xml'],['theme','../theme/theme1.xml']])
      put('ppt/slideLayouts/slideLayout1.xml',`<p:sldLayout ${xmlns} type="blank" preserve="1"><p:cSld name="Blank">${tree}</p:spTree></p:cSld></p:sldLayout>`,'presentationml.slideLayout')
      rels('ppt/slideLayouts/_rels/slideLayout1.xml.rels',[['slideMaster','../slideMasters/slideMaster1.xml']])
      rels('ppt/_rels/presentation.xml.rels',[['slideMaster','slideMasters/slideMaster1.xml'],...pages.map((_,i)=>['slide','slides/slide'+(i+1)+'.xml'])])
      pages.forEach(([title,...body],i)=>{
        const lead = i===0
        const shapes = box(2,450000,500000,1500,lead?'91CEFF':'2361CE',[String(i+1).padStart(2,'0')+'    /    '+pages.length]) +
          box(3,1070000,1240000,title.length>30?2600:3600,lead?'FFFFFF':'182A41',[title.replace(/^#+ /,'')]) +
          box(4,2500000,3900000,body.join('').length>135||body.length>6?1600:2200,lead?'D4E6FF':'314761',body.length?body:[''])
        put('ppt/slides/slide'+(i+1)+'.xml',`<p:sld ${xmlns}><p:cSld><p:bg><p:bgPr><a:solidFill><a:srgbClr val="${lead?'163862':'F4F8FF'}"/></a:solidFill></p:bgPr></p:bg>${tree}${shapes}</p:spTree></p:cSld></p:sld>`,'presentationml.slide')
        rels('ppt/slides/_rels/slide'+(i+1)+'.xml.rels',[['slideLayout','../slideLayouts/slideLayout1.xml']])
      })
    })
}

export function officeFile(ext,text) {
  const lines = text.split('\n')
  if (!text.trim() || lines.length > 5000 || /[\x00-\x08\x0b\x0c\x0e-\x1f\ufffe\uffff]/u.test(text)) throw Error('content')
  switch(ext) {
    case 'docx': return document(lines)
    case 'xlsx': return spreadsheet(lines)
    case 'pptx': return presentation(text)
    default: throw Error('format')
  }
}
