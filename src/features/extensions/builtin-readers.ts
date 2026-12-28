import type { ExtensionInput, ExtensionOutput, ExtensionPackage } from "../../shared/extension-types";

// Each function is serialized as a standalone module. Keep dependencies inside its body.
function overview({ text, title, analysis, format }: ExtensionInput): ExtensionOutput {
  const chinese = (text.match(/[\u3400-\u9fff]/g) ?? []).length;
  const words = (text.match(/[a-zA-Z]+(?:['’-][a-zA-Z]+)*/g) ?? []).length;
  const headings = format === "markdown" ? (analysis?.headings ?? []) : [];
  const minutes = Math.max(1, Math.ceil(chinese / 400 + words / 200));
  const headingLabel = (heading: { depth: number; text: string }) =>
    `${"#".repeat(heading.depth)} ${heading.text.replace(/\s+/g, " ").trim() || "（空标题）"}`;
  return {
    report:
      `${title}\n\n中文字符：${chinese}\n英文词数：${words}\n预计阅读：${minutes} 分钟\n\n` +
      (headings.length
        ? `文档大纲\n${headings.map((heading) => `${"#".repeat(heading.depth)} ${heading.text}`).join("\n")}`
        : "未找到 Markdown 标题。"),
    ...(headings.length
      ? {
          findings: headings.map(({ line, from, to, depth, text }) => ({
            line,
            from,
            to,
            label: headingLabel({ depth, text }),
          })),
          files: [{ name: "文档大纲.md", content: headings.map(headingLabel).join("\n\n") + "\n" }],
        }
      : {}),
  };
}
function tidy({ text, analysis }: ExtensionInput): ExtensionOutput {
  const ranges = analysis?.protectedRanges ?? [];
  const lines = text.split(/(\r\n|\n|\r)/);
  let empty = 0,
    offset = 0,
    rangeIndex = 0;
  const out: string[] = [];
  for (let i = 0; i < lines.length; i += 2) {
    const line = lines[i],
      ending = lines[i + 1] ?? "";
    while (rangeIndex < ranges.length && ranges[rangeIndex].to <= offset) rangeIndex++;
    const range = ranges[rangeIndex];
    const protectedLine = range && range.from <= offset + line.length && range.to > offset;
    if (protectedLine || line.trim()) {
      empty = 0;
      out.push(line, ending);
    } else if (++empty <= 1) out.push(line, ending);
    offset += line.length + ending.length;
  }
  return { replacement: out.join(""), report: "已整理多余空行；代码块、文档属性和 Markdown 硬换行保持原样。" };
}
function tasks({ analysis, title }: ExtensionInput): ExtensionOutput {
  const tasks = analysis!.tasks;
  const pending = tasks.filter((task) => !task.checked);
  const done = tasks.filter((task) => task.checked);
  const lines = (items: typeof tasks) =>
    items.map((task) => `- [${task.checked ? "x" : " "}] ${task.text}（原文第 ${task.line} 行）`).join("\n");
  const report = `${title} · 待办清单\n\n未完成 ${pending.length} 项，已完成 ${done.length} 项。`;
  return {
    report: report + (!tasks.length ? "\n未找到 Markdown 复选任务，例如 - [ ] 待办。" : ""),
    findings: [...pending, ...done].map((task) => ({
      ...task,
      label: `${task.checked ? "已完成" : "待办"} · ${task.text}`,
    })),
    files: tasks.length
      ? [
          {
            name: "待办清单.md",
            content: `# ${title} · 待办\n\n## 未完成\n\n${lines(pending) || "无"}\n\n## 已完成\n\n${lines(done) || "无"}\n`,
          },
        ]
      : [],
  };
}
function links({ analysis, title }: ExtensionInput): ExtensionOutput {
  const links = analysis!.links;
  const unique = new Set(links.map((link) => link.url));
  return {
    report: `${title} · 链接清单\n\n共 ${links.length} 处引用，${unique.size} 个不同目标。包括 Markdown 链接、图片和引用式链接；不包含双链。仅整理当前文档，没有联网检查有效性。`,
    findings: links.map((link) => ({
      ...link,
      label: `${link.image ? "图片" : "链接"} · ${link.text || "未命名"}`,
      detail: link.url || "目标为空",
    })),
    files: links.length
      ? [
          {
            name: "链接清单.md",
            content:
              `# ${title} · 链接清单\n\n` +
              links
                .map((link) => `- 第 ${link.line} 行 · ${link.text || "未命名"}\n  ${link.url || "目标为空"}`)
                .join("\n\n") +
              "\n",
          },
        ]
      : [],
  };
}
function tables({ analysis, title }: ExtensionInput): ExtensionOutput {
  const tables = analysis!.tables;
  const cell = (text: string) => {
    // Spreadsheet programs can execute formula-looking text; preserve it as text.
    const literal = /^[\s]*[=+@-]|^[\t\r\n]/.test(text) ? "'" + text : text;
    return '"' + literal.replaceAll('"', '""') + '"';
  };
  return {
    report:
      `${title} · 表格导出\n\n找到 ${tables.length} 张 Markdown 表格。每张表单独导出 UTF-8 CSV，保留表头与行列，单元格取可读文字。以公式符号开头的值加单引号，防止电子表格将原文当公式执行。` +
      (tables.length > 32 ? "\n本次只导出前 32 张，请拆分文档后导出剩余表格。" : ""),
    findings: tables.map((table, index) => ({
      ...table,
      label: `表格 ${index + 1} · ${Math.max(0, table.rows.length - 1)} 行数据`,
      detail: table.rows[0]?.join(" · "),
    })),
    files: tables.slice(0, 32).map((table, index) => ({
      name: `表格-${index + 1}.csv`,
      content:
        "\uFEFF" +
        table.rows
          .map((row) => Array.from({ length: table.rows[0].length }, (_, i) => cell(row[i] ?? "")).join(","))
          .join("\r\n") +
        "\r\n",
    })),
  };
}
function health({ analysis, title }: ExtensionInput): ExtensionOutput {
  const { headings, links } = analysis!;
  const findings: NonNullable<ExtensionOutput["findings"]> = [];
  const seen = new Set<string>();
  let depth = 0;
  for (const heading of headings) {
    if (depth && heading.depth > depth + 1)
      findings.push({
        ...heading,
        label: "标题层级跳跃",
        detail: `从 ${depth} 级跳到 ${heading.depth} 级，检查是否缺少中间章节。`,
      });
    const normalized = heading.text.trim().toLocaleLowerCase();
    if (seen.has(normalized))
      findings.push({ ...heading, label: "重复标题", detail: `“${heading.text}”出现多次；若需引用章节，请核对目标。` });
    if (!normalized) findings.push({ ...heading, label: "空标题", detail: "补充标题文字，便于目录导航。" });
    seen.add(normalized);
    depth = heading.depth;
  }
  for (const link of links) {
    if (!link.url) findings.push({ ...link, label: "链接目标为空", detail: "补充链接目标，或改为普通文字。" });
    if (!link.text.trim())
      findings.push({ ...link, label: link.image ? "图片缺少替代文字" : "链接缺少说明", detail: link.url });
  }
  const report = `${title} · 文档体检\n\n${headings.some((h) => h.depth === 1) ? "已包含一级标题。" : "建议添加一级标题，方便识别文档主题。"}\n发现 ${findings.length} 处可核对的结构问题。重复标题也可能是有意安排，请按实际内容判断。这里只检查结构，不检查事实或外部链接有效性。`;
  return {
    report,
    findings,
    files: [
      {
        name: "文档体检.md",
        content:
          report +
          "\n\n" +
          findings.map((item) => `- 第 ${item.line} 行 · ${item.label}：${item.detail}`).join("\n") +
          "\n",
      },
    ],
  };
}

export const practicalReaders: ExtensionPackage[] = [
  {
    id: "moyang.task-extract",
    name: "待办提取",
    description: "从当前笔记提取未完成与已完成任务，回到原文核对，导出独立清单。",
    command: "提取文档待办",
    run: tasks,
  },
  {
    id: "moyang.link-inventory",
    name: "链接清单",
    description: "集中查看正文里的链接、图片和引用式链接，附原文位置并导出。",
    command: "整理文档链接",
    run: links,
  },
  {
    id: "moyang.table-export",
    name: "表格导出",
    description: "将 Markdown 表格分别导出为中文友好的 CSV，供电子表格继续整理。",
    command: "导出文档表格",
    run: tables,
  },
  {
    id: "moyang.document-health",
    name: "文档体检",
    description: "核对标题跳级、重复标题、空链接与图片说明，定位后自行修改。",
    command: "检查文档结构",
    run: health,
  },
].map(({ command, run, ...metadata }) => ({
  ...metadata,
  format: "moyang-extension",
  version: "1.0.0",
  minAppVersion: "0.14.0",
  kind: "reader",
  author: "Moyang",
  license: "MIT",
  homepage: "https://github.com/MY-moss/moyang_Reader",
  formats: ["markdown"],
  documentAnalysis: true,
  readme:
    "打开 Markdown 文档后，从此页直接运行，或在阅读页的更多操作中选择阅读插件。只处理当前文档，不联网，不修改正文；代码块和文档属性不会当作正文解析。结果可点击定位、复制或导出。",
  entry: "main.js",
  commands: [{ id: "run", name: command }],
  files: { "main.js": `export default ${run.toString()}` },
}));

export const basicReaders: ExtensionPackage[] = [
  {
    id: "moyang.reading-report",
    name: "阅读概览",
    version: "1.0.2",
    description: "统计中文字符、英文词数、标题与阅读时间，并列出可定位、导出的文档大纲。",
    readme:
      "打开一份文档，运行“生成阅读概览”。只读取当前页，不修改内容，不联网。Markdown 大纲识别正式标题，忽略代码示例与文档属性。点击每个标题条目可定位原文，也可以单独导出 Markdown 大纲。阅读时长按每分钟约 400 个汉字或 200 个英文词估算。",
    formats: ["markdown", "text", "docx"],
    command: { id: "report", name: "生成阅读概览" },
    run: overview,
  },
  {
    id: "moyang.tidy-markdown",
    name: "段落留白整理",
    version: "1.0.1",
    description: "把连续多余空行收为一个段落间隔，保留代码块、文档属性、硬换行与原换行格式。",
    readme:
      "运行后先显示修改前后内容，采用后可用原有撤销恢复。仅整理 Markdown/TXT 的多余空行，不重排文字或更改链接；Markdown 的围栏代码、缩进代码和文档属性保持原样。",
    formats: ["markdown", "text"],
    command: { id: "tidy", name: "整理段落留白", modifiesDocument: true },
    run: tidy,
  },
].map(({ command, run, version, ...metadata }) => ({
  ...metadata,
  format: "moyang-extension",
  version,
  minAppVersion: "0.17.0",
  kind: "reader",
  author: "Moyang",
  license: "MIT",
  homepage: "https://github.com/MY-moss/moyang_Reader",
  formats: metadata.formats as ExtensionPackage["formats"],
  documentAnalysis: true,
  entry: "main.js",
  commands: [command],
  files: { "main.js": `export default ${run.toString()}` },
}));
