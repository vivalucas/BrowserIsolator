#!/usr/bin/env python3
"""Read-only checks for AI Project Kit documents; Python 3.10+, no dependencies."""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path, PurePosixPath
from urllib.parse import unquote, urlsplit

REQUIRED = ('AGENTS.md', 'CLAUDE.md', 'handbook/README.md', 'handbook/00-project-overview.md', 'handbook/01-current-status.md', 'handbook/02-function-design.md', 'handbook/03-ui-design.md', 'handbook/04-project-architecture.md', 'handbook/05-data-design.md', 'handbook/06-api-design.md', 'handbook/07-environment.md', 'handbook/08-deployment.md', 'handbook/09-current-plan.md', 'handbook/10-quality.md', 'handbook/11-decisions.md', 'handbook/12-references.md', 'handbook/13-operation-guide.md')
LINK = re.compile(r'!?\[[^\]\n]*\]\(\s*(<[^>\n]+>|[^\s)]+)(?:\s+"[^"\n]*")?\s*\)')
PLACEHOLDER = re.compile(r'待填写|待初始化|尚未初始化|YYYY-MM-DD')
PROJECT_ID = re.compile(r'[a-z0-9][a-z0-9_-]*\Z')
PROJECT_REF = re.compile(r'`(project://[^`\s]+)`')


def read_config(root: Path, name: str, errors: list[str]) -> dict:
    path = root / 'handbook' / name
    if not path.exists() and not path.is_symlink():
        return {}
    if not path.resolve().is_relative_to(root):
        errors.append(f'配置位于项目外部：handbook/{name}')
        return {}
    try:
        data = json.loads(path.read_text(encoding='utf-8-sig'))
        if not isinstance(data, dict) or not isinstance(data.get('projects'), dict):
            raise ValueError('必须含 projects 对象')
        if any(not PROJECT_ID.fullmatch(key) for key in data['projects']):
            raise ValueError('项目标识仅允许小写字母、数字、下划线和短横线')
        return data
    except (OSError, UnicodeError, ValueError) as exc:
        errors.append(f'无法读取配置 handbook/{name}：{exc}')
        return {}


def project_context(root: Path, errors: list[str]) -> tuple[dict, dict, str]:
    shared = read_config(root, 'projects.json', errors).get('projects', {})
    for key, entry in shared.items():
        if (not isinstance(entry, dict) or 'repository' not in entry
                or (entry['repository'] is not None
                    and (not isinstance(entry['repository'], str) or not entry['repository'].strip()))):
            errors.append(f'仓库身份无效：{key}；repository 需为非空字符串或 null（无 Git）')
    local = read_config(root, 'project-locations.local.json', errors)
    if not local:
        return shared, {}, '缺少本机目录绑定'
    if not isinstance(local.get('device'), str) or not local['device'].strip():
        errors.append('本机绑定缺少非空 device 名称')
    if local.get('platform') not in ('darwin', 'win32', 'linux'):
        errors.append('本机绑定 platform 需为 darwin / win32 / linux')
        return shared, {}, '本机绑定平台无效'
    if local['platform'] != sys.platform:
        return shared, {}, f'本机绑定平台不符：{local["platform"]}，当前 {sys.platform}'
    locations = {}
    for key, value in local['projects'].items():
        if key not in shared:
            errors.append(f'本机绑定引用未登记项目：{key}')
        if not isinstance(value, str) or not value.strip() or not Path(value).is_absolute():
            errors.append(f'本机绑定需为当前平台的绝对目录：{key}')
        else:
            locations[key] = Path(value)
    return shared, locations, '该项目尚未绑定本机目录'


def resolve_project(target: str, context: tuple[dict, dict, str], errors: list[str],
                    warnings: list[str], strict: bool = False) -> Path | None:
    shared, locations, unavailable = context
    try:
        parts = urlsplit(target)
        relative = unquote(parts.path).removeprefix('/')
        if (parts.scheme != 'project' or not PROJECT_ID.fullmatch(parts.netloc)
                or parts.query or not relative or relative.startswith('/')
                or '\\' in relative or ':' in relative
                or any(part in ('.', '..', '') for part in relative.split('/'))):
            raise ValueError('需为 project://项目标识/仓库内路径#可选章节，路径不得越界')
    except ValueError as exc:
        errors.append(f'无效跨项目路由：{target}（{exc}）')
        return None
    if parts.netloc not in shared:
        errors.append(f'跨项目路由未登记身份：{target}')
        return None
    location = locations.get(parts.netloc)
    if location is None or not location.is_dir():
        reason = unavailable if location is None else '本机绑定目录不存在或不可访问'
        (errors if strict else warnings).append(f'跨项目来源未验证：{target}（{reason}）')
        return None
    source_root = location.resolve()
    source = source_root.joinpath(*PurePosixPath(relative).parts).resolve()
    if not source.is_relative_to(source_root):
        errors.append(f'跨项目路由越出来源仓库：{target}')
    elif not source.is_file():
        errors.append(f'失效跨项目文件：{target}')
    else:
        return source
    return None


def prose(text: str) -> str:
    """Ignore fenced examples and comments when inspecting instructions."""
    lines = []
    fence = None
    for line in text.splitlines():
        match = re.match(r'^\s*(`{3,}|~{3,})', line)
        if match:
            mark = match.group(1)
            if fence is None:
                fence = mark
            elif mark[0] == fence[0] and len(mark) >= len(fence):
                fence = None
            continue
        if fence is None:
            lines.append(line)
    return re.sub(r'<!--.*?-->', '', '\n'.join(lines), flags=re.S)


def inspect(root: Path, strict_init: bool = False, strict_routes: bool = False,
            routes_only: bool = False, extra_documents: tuple[str, ...] = ()) -> tuple[list[str], list[str], int]:
    root = root.resolve()
    errors: list[str] = []
    warnings: list[str] = []
    context = project_context(root, errors)
    for name in (() if routes_only else REQUIRED):
        if not (root / name).is_file():
            errors.append(f'缺少核心文件：{name}')
    candidates = [root / name for name in ('AGENTS.md', 'CLAUDE.md')]
    docs = root / 'handbook'
    if docs.is_dir():
        candidates.extend(sorted(docs.rglob('*.md')))
    if routes_only:
        candidates.extend(root / name for name in ('README.md', 'KB_INDEX.md', 'AI_RULES.md', 'CCO_USAGE.md'))
    for name in extra_documents:
        path = root / name
        if Path(name).is_absolute() or not path.resolve().is_relative_to(root):
            errors.append(f'额外文档不得位于项目外部：{name}')
        elif not path.is_file():
            errors.append(f'额外文档不存在：{name}')
        else:
            candidates.append(path)
    candidates = list(dict.fromkeys(candidates))
    texts: dict[Path, str] = {}
    for path in candidates:
        if not path.is_file():
            continue
        if not path.resolve().is_relative_to(root):
            errors.append(f'文档链接到项目外部：{path.relative_to(root)}')
            continue
        rel = path.relative_to(root).as_posix()
        try:
            text = path.read_text(encoding='utf-8')
        except (OSError, UnicodeError) as exc:
            errors.append(f'无法读取 UTF-8 文档：{rel} ({type(exc).__name__})')
            continue
        texts[path] = prose(text)
        limit = 5000 if rel in ('AGENTS.md', 'handbook/01-current-status.md') else 12000
        if not routes_only and len(text) > limit:
            warnings.append(f'篇幅提醒：{rel} 共 {len(text)} 字符，参考阈值 {limit}；检查是否需要按主题拆分，不要机械删除')
        if not routes_only and rel in ('handbook/00-project-overview.md', 'handbook/01-current-status.md') and PLACEHOLDER.search(texts[path]):
            message = f'项目事实尚未填好：{rel}'
            (errors if strict_init else warnings).append(message)
        routes = set(PROJECT_REF.findall(texts[path]))
        for match in LINK.finditer(texts[path]):
            target = match.group(1).strip('<>')
            parts = urlsplit(target)
            if parts.scheme == 'project':
                routes.add(target)
                continue
            if routes_only or parts.scheme or parts.netloc or not parts.path:
                continue
            resolved = (path.parent / unquote(parts.path)).resolve()
            if not resolved.is_relative_to(root):
                errors.append(f'不可移植的项目外链接：{rel} → {target}')
            elif not resolved.exists():
                errors.append(f'失效文件链接：{rel} → {target}')
        for target in sorted(routes):
            resolve_project(target, context, errors, warnings, strict_routes)
    claude = texts.get(root / 'CLAUDE.md', '')
    if not routes_only and (root / 'CLAUDE.md').is_file() and not re.search(r'^\s*@AGENTS\.md\s*$', claude, re.M):
        errors.append('CLAUDE.md 缺少单独一行的 @AGENTS.md 导入')
    return errors, warnings, len(texts)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[2], help='目标业务项目根目录')
    parser.add_argument('--strict-init', action='store_true', help='将核心项目事实占位符视为错误')
    parser.add_argument('--strict-routes', action='store_true', help='将无法在本机验证的跨项目来源视为错误')
    parser.add_argument('--routes-only', action='store_true', help='仅检查跨项目地址与配置，保留专用知识库/轻量文档结构')
    parser.add_argument('--document', action='append', default=[], help='额外检查的仓库内文档，可重复传入')
    parser.add_argument('--resolve', help='只解析一个 project:// 地址，输出本机文件位置；不读正文或同步仓库')
    args = parser.parse_args()
    if args.resolve:
        errors: list[str] = []
        context = project_context(args.root.resolve(), errors)
        source = resolve_project(args.resolve, context, errors, [], strict=True)
        for item in errors:
            print(f'ERROR {item}')
        if source is not None and not errors:
            print(source)
            return 0
        return 1
    errors, warnings, count = inspect(args.root, args.strict_init, args.strict_routes,
                                     args.routes_only, tuple(args.document))
    for item in warnings:
        print(f'WARN {item}')
    for item in errors:
        print(f'ERROR {item}')
    print(f'检查 {count} 个 Markdown 文件；错误 {len(errors)}，提醒 {len(warnings)}。未修改文件。')
    print(('范围：仅跨项目地址、配置与本机来源文件。' if args.routes_only else
           '范围：核心文件、Claude 导入、行内本地链接、跨项目地址与本机来源文件、篇幅。')
          + '不检查仓库身份、Git 新旧、锚点、引用式链接、网络可用性、内容真实性或模型执行情况。')
    return 1 if errors else 0


if __name__ == '__main__':
    raise SystemExit(main())
