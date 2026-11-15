import workerSrc from 'pdfjs-dist/build/pdf.worker.min.mjs?url'

export const ACCEPTED_FILE_TYPES =
  '.txt,.md,.markdown,.csv,.json,.log,.html,.htm,.xml,.yml,.yaml,.pdf,.docx'

export const MAX_FILE_BYTES = 20 * 1024 * 1024

const TEXT_EXTENSIONS = new Set([
  'txt',
  'md',
  'markdown',
  'csv',
  'json',
  'log',
  'html',
  'htm',
  'xml',
  'yml',
  'yaml',
])

const PDF_EXTENSION = 'pdf'
const DOCX_EXTENSION = 'docx'

export function fileExtension(name: string): string {
  const index = name.lastIndexOf('.')
  return index === -1 ? '' : name.slice(index + 1).toLowerCase()
}

export function isSupportedFile(file: File): boolean {
  const extension = fileExtension(file.name)
  return extension === PDF_EXTENSION || extension === DOCX_EXTENSION || TEXT_EXTENSIONS.has(extension)
}

export function formatFileSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(0)} KB`
  return `${(bytes / (1024 * 1024)).toFixed(1)} MB`
}

function stripHtml(html: string): string {
  const parsed = new DOMParser().parseFromString(html, 'text/html')
  parsed.querySelectorAll('script, style, noscript').forEach((node) => node.remove())
  return parsed.body?.textContent ?? ''
}

async function extractPdf(file: File): Promise<string> {
  const pdfjs = await import('pdfjs-dist')
  pdfjs.GlobalWorkerOptions.workerSrc = workerSrc

  const data = new Uint8Array(await file.arrayBuffer())
  const loadingTask = pdfjs.getDocument({ data })
  const document = await loadingTask.promise
  const pages: string[] = []

  for (let pageNumber = 1; pageNumber <= document.numPages; pageNumber += 1) {
    const page = await document.getPage(pageNumber)
    const content = await page.getTextContent()
    const text = content.items
      .map((item) => ('str' in item ? item.str : ''))
      .join(' ')
      .replace(/\s+/g, ' ')
      .trim()
    if (text) pages.push(text)
  }

  await loadingTask.destroy()
  return pages.join('\n\n')
}

async function extractDocx(file: File): Promise<string> {
  const mammoth = (await import('mammoth/mammoth.browser.js')).default
  const result = await mammoth.extractRawText({ arrayBuffer: await file.arrayBuffer() })
  return result.value
}

export async function extractTextFromFile(file: File): Promise<string> {
  if (!isSupportedFile(file)) {
    throw new Error('Formato no compatible')
  }
  if (file.size > MAX_FILE_BYTES) {
    throw new Error('El archivo supera los 20 MB')
  }

  const extension = fileExtension(file.name)
  let text: string

  if (extension === PDF_EXTENSION) {
    text = await extractPdf(file)
  } else if (extension === DOCX_EXTENSION) {
    text = await extractDocx(file)
  } else {
    text = await file.text()
    if (extension === 'html' || extension === 'htm') {
      text = stripHtml(text)
    }
  }

  const normalized = text.replace(/\r\n/g, '\n').replace(/[ \t]+/g, ' ').trim()

  if (!normalized) {
    throw new Error('El archivo no contiene texto legible')
  }

  return normalized
}
