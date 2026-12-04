// The receipt as a PDF file, made in the browser from the receipt on the page: the same paper, at a fixed A4 width
// whatever the phone, saved straight to the device (no print dialog). The two libraries load only when asked.

const PAPER = 760          // px: the receipt's width on paper, as on a computer screen

export async function downloadReceiptPdf(el: HTMLElement, file: string) {
  const [{ default: html2canvas }, { jsPDF }] = await Promise.all([import('html2canvas-pro'), import('jspdf')])
  // A copy at the paper's width, kept in the same place in the page (so it has the same styles), out of sight.
  const holder = document.createElement('div')
  holder.setAttribute('aria-hidden', 'true')
  holder.style.cssText = `position:fixed;left:-${PAPER * 3}px;top:0;width:${PAPER}px;pointer-events:none;`
  const copy = el.cloneNode(true) as HTMLElement
  copy.classList.add('is-pdf')
  copy.querySelectorAll('[data-pdf-skip]').forEach((n) => n.remove())
  holder.appendChild(copy)
  ;(el.parentElement ?? document.body).appendChild(holder)
  try {
    await document.fonts?.load("600 28px 'SF Sign'").catch(() => undefined)
    await document.fonts?.ready
    const canvas = await html2canvas(copy, { scale: 2, backgroundColor: '#ffffff', logging: false, useCORS: true })
    const pdf = new jsPDF({ unit: 'mm', format: 'a4', compress: true })
    const pw = 210, ph = 297, m = 12
    let w = pw - 2 * m
    let h = (canvas.height * w) / canvas.width
    if (h > ph - 2 * m) { h = ph - 2 * m; w = (canvas.width * h) / canvas.height }
    pdf.addImage(canvas.toDataURL('image/jpeg', 0.92), 'JPEG', (pw - w) / 2, m, w, h)
    pdf.setProperties({ title: file.replace(/\.pdf$/i, ''), creator: 'Shaan Fitness' })
    pdf.save(file)
  } finally {
    holder.remove()
  }
}
