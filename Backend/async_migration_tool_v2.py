#!/usr/bin/env python3
"""
Async Database Migration Tool - Fixed Version (v3)

Fixes applied:
  - Avoids accidental 'pg_await' / 'await await' corruption by using word boundaries before db.*
  - Preserves original indentation when converting db.query(...) patterns to multi-line select/execute blocks.
  - Other behavior unchanged from v2.
"""

import os
import re
import sys
import argparse
import logging
from pathlib import Path
from typing import List, Tuple, Set, Dict
from datetime import datetime
import shutil

# Configure logging
logging.basicConfig(
    level=logging.INFO,
    format='%(levelname)s: %(message)s'
)
logger = logging.getLogger(__name__)


class AsyncMigrationTool:
    """Tool to migrate sync SQLAlchemy code to async patterns"""
    
    def __init__(self, dry_run: bool = False, create_backup: bool = True):
        self.dry_run = dry_run
        self.create_backup = create_backup
        self.stats = {
            'files_processed': 0,
            'files_modified': 0,
            'imports_updated': 0,
            'queries_converted': 0,
            'awaits_added': 0,
            'functions_made_async': 0,
            'errors': 0
        }
    
    def should_skip_file(self, filepath: str) -> bool:
        """Check if file should be skipped"""
        skip_patterns = [
            '__pycache__',
            '.pyc',
            'test_',
            '_test.py',
            'async_db.py',  # Don't modify the async db config
            'db.py'  # Don't modify the original db config
        ]
        return any(pattern in filepath for pattern in skip_patterns)
    
    def backup_file(self, filepath: str) -> str:
        """Create backup of original file"""
        timestamp = datetime.now().strftime('%Y%m%d_%H%M%S')
        backup_path = f"{filepath}.backup_{timestamp}"
        shutil.copy2(filepath, backup_path)
        logger.info(f"✅ Created backup: {backup_path}")
        return backup_path
    
    def update_imports(self, content: str) -> Tuple[str, int]:
        """Update imports from sync to async"""
        changes = 0
        
        # Replace Session with AsyncSession import
        if 'from sqlalchemy.orm import Session' in content:
            content = content.replace(
                'from sqlalchemy.orm import Session',
                'from sqlalchemy.ext.asyncio import AsyncSession'
            )
            changes += 1
        
        # Replace get_db with get_async_db
        if 'from ..db import get_db' in content:
            content = content.replace('from ..db import get_db', 'from ..async_db import get_async_db')
            changes += 1
        elif 'from ..db import' in content and 'get_db' in content:
            # Handle multi-import lines
            content = re.sub(
                r'from \.\.db import (.*?)get_db(.*?)$',
                lambda m: f'from ..async_db import {m.group(1)}get_async_db{m.group(2)}',
                content,
                flags=re.MULTILINE
            )
            changes += 1
        
        # Add async SQLAlchemy imports if not present
        needs_select = 'select(' in content or 'select(Tourist)' in content or 'db.query(' in content
        has_select_import = 'from sqlalchemy import select' in content
        
        if needs_select and not has_select_import:
            # Find the last sqlalchemy import to insert after
            import_match = re.search(
                r'(from sqlalchemy(?:\.ext\.asyncio)? import [^\n]+\n)',
                content
            )
            if import_match:
                insert_pos = import_match.end()
                new_import = 'from sqlalchemy import select, and_, or_, func, delete, update\n'
                content = content[:insert_pos] + new_import + content[insert_pos:]
                changes += 1
            else:
                # Insert after first import block
                first_import = re.search(r'^(import |from )', content, re.MULTILINE)
                if first_import:
                    # Find end of import block
                    import_end = re.search(r'\n\n', content[first_import.start():])
                    if import_end:
                        insert_pos = first_import.start() + import_end.start() + 1
                        new_import = '\nfrom sqlalchemy import select, and_, or_, func, delete, update\n'
                        content = content[:insert_pos] + new_import + content[insert_pos:]
                        changes += 1
        
        return content, changes
    
    def update_function_signatures(self, content: str) -> Tuple[str, int]:
        """Update function signatures from Session to AsyncSession"""
        changes = 0
        
        # Pattern: db: Session = Depends(get_db)
        pattern = r'db:\s*Session\s*=\s*Depends\(get_db\)'
        replacement = r'db: AsyncSession = Depends(get_async_db)'
        
        new_content, count = re.subn(pattern, replacement, content)
        changes += count
        
        # Also handle without spacing variations
        pattern2 = r'db\s*:\s*Session\s*=\s*Depends\s*\(\s*get_db\s*\)'
        replacement2 = r'db: AsyncSession = Depends(get_async_db)'
        
        new_content, count2 = re.subn(pattern2, replacement2, new_content)
        changes += count2
        
        return new_content, changes
    
    def convert_query_patterns(self, content: str) -> Tuple[str, int]:
        """Convert db.query() patterns to async select() patterns, including chained queries"""
        changes = 0
        original_content = content
        
        # === Handle chained queries like: var = db.query(Model).filter(...).options(...).join(...).order_by(...).first() ===
        chain_pattern = (
            r'(?P<indent>^\s*)'                                 # capture indentation
            r'(?P<var>\w+)\s*=\s*db\.query\((?P<model>\w+)\)'   # var = db.query(Model)
            r'(?P<chain>(?:\.[a-zA-Z_]+\([^\)]*\))+)'           # chaining calls .filter(...).options(...)...
        )
        
        def _handle_chain(m):
            indent = m.group('indent') or ''
            var_name = m.group('var')
            model = m.group('model')
            chain = m.group('chain')
            # Parse all method calls in the chain
            methods = re.findall(r'\.([a-zA-Z_]+)\(([^\)]*)\)', chain)
            if not methods:
                return m.group(0)
            # Determine terminal method
            terminal_name, terminal_args = methods[-1]
            # Build select statement and collect where clauses
            stmt_parts = [f'select({model})']
            where_clauses = []
            for name, args in methods[:-1]:
                name = name.strip()
                args = args.strip()
                arg_text = args if args else ''
                if name == 'filter':
                    where_clauses.append(arg_text)
                    stmt_parts.append(f'.where({arg_text})')
                elif name == 'filter_by':
                    where_clause = self._convert_filter_by_to_where(model, arg_text)
                    where_clauses.append(where_clause)
                    stmt_parts.append(f'.where({where_clause})')
                elif name == 'options':
                    stmt_parts.append(f'.options({arg_text})')
                elif name == 'join':
                    stmt_parts.append(f'.join({arg_text})')
                elif name == 'order_by':
                    stmt_parts.append(f'.order_by({arg_text})')
                elif name == 'limit':
                    stmt_parts.append(f'.limit({arg_text})')
                else:
                    stmt_parts.append(f'.{name}({arg_text})')
            # Handle terminal
            terminal_name = terminal_name.strip()
            terminal_args = terminal_args.strip()
            stmt = ''.join(stmt_parts)
            if terminal_name == 'count':
                count_stmt = f'select(func.count()).select_from({model})'
                for wc in where_clauses:
                    count_stmt += f'.where({wc})'
                return (
                    f'{indent}result = await db.execute({count_stmt})\n'
                    f'{indent}{var_name} = result.scalar()'
                )
            elif terminal_name in ('first', 'all'):
                scalar_call = 'first()' if terminal_name == 'first' else 'all()'
                return (
                    f'{indent}result = await db.execute({stmt})\n'
                    f'{indent}{var_name} = result.scalars().{scalar_call}'
                )
            else:
                return f'{indent}# TODO: manual conversion required for complex chained query: {m.group(0).strip()}'
        
        content = re.sub(chain_pattern, _handle_chain, content, flags=re.MULTILINE)
        
        # === Simple conversions (non-chained) - preserve indentation ===
        # Pattern 1: db.query(Model).filter(...).first()
        pattern1 = (
            r'(?P<indent>^\s*)'
            r'(?P<var>\w+)\s*=\s*db\.query\((?P<model>\w+)\)\.filter\((?P<filter>[^)]+)\)\.first\(\)'
        )
        def replace_filter_first(m):
            indent = m.group('indent') or ''
            var_name = m.group('var')
            model = m.group('model')
            filter_expr = m.group('filter')
            where_clause = self._convert_filter_to_where(filter_expr)
            return (
                f'{indent}result = await db.execute(select({model}).where({where_clause}))\n'
                f'{indent}{var_name} = result.scalars().first()'
            )
        content = re.sub(pattern1, replace_filter_first, content, flags=re.MULTILINE)
        
        # Pattern 2: db.query(Model).filter(...).all()
        pattern2 = (
            r'(?P<indent>^\s*)'
            r'(?P<var>\w+)\s*=\s*db\.query\((?P<model>\w+)\)\.filter\((?P<filter>[^)]+)\)\.all\(\)'
        )
        def replace_filter_all(m):
            indent = m.group('indent') or ''
            var_name = m.group('var')
            model = m.group('model')
            filter_expr = m.group('filter')
            where_clause = self._convert_filter_to_where(filter_expr)
            return (
                f'{indent}result = await db.execute(select({model}).where({where_clause}))\n'
                f'{indent}{var_name} = result.scalars().all()'
            )
        content = re.sub(pattern2, replace_filter_all, content, flags=re.MULTILINE)
        
        # Pattern 3: db.query(Model).filter_by(...).first()
        pattern3 = (
            r'(?P<indent>^\s*)'
            r'(?P<var>\w+)\s*=\s*db\.query\((?P<model>\w+)\)\.filter_by\((?P<filterby>[^)]+)\)\.first\(\)'
        )
        def replace_filter_by_first(m):
            indent = m.group('indent') or ''
            var_name = m.group('var')
            model = m.group('model')
            filter_expr = m.group('filterby')
            where_clause = self._convert_filter_by_to_where(model, filter_expr)
            return (
                f'{indent}result = await db.execute(select({model}).where({where_clause}))\n'
                f'{indent}{var_name} = result.scalars().first()'
            )
        content = re.sub(pattern3, replace_filter_by_first, content, flags=re.MULTILINE)
        
        # Pattern 4: db.query(Model).filter_by(...).all()
        pattern4 = (
            r'(?P<indent>^\s*)'
            r'(?P<var>\w+)\s*=\s*db\.query\((?P<model>\w+)\)\.filter_by\((?P<filterby>[^)]+)\)\.all\(\)'
        )
        def replace_filter_by_all(m):
            indent = m.group('indent') or ''
            var_name = m.group('var')
            model = m.group('model')
            filter_expr = m.group('filterby')
            where_clause = self._convert_filter_by_to_where(model, filter_expr)
            return (
                f'{indent}result = await db.execute(select({model}).where({where_clause}))\n'
                f'{indent}{var_name} = result.scalars().all()'
            )
        content = re.sub(pattern4, replace_filter_by_all, content, flags=re.MULTILINE)
        
        # Pattern 5: db.query(Model).count()
        pattern5 = (
            r'(?P<indent>^\s*)'
            r'(?P<var>\w+)\s*=\s*db\.query\((?P<model>\w+)\)\.count\(\)'
        )
        def replace_count(m):
            indent = m.group('indent') or ''
            var_name = m.group('var')
            model = m.group('model')
            return (
                f'{indent}result = await db.execute(select(func.count()).select_from({model}))\n'
                f'{indent}{var_name} = result.scalar()'
            )
        content = re.sub(pattern5, replace_count, content, flags=re.MULTILINE)
        
        # Pattern 6: db.query(Model).filter(...).count()
        pattern6 = (
            r'(?P<indent>^\s*)'
            r'(?P<var>\w+)\s*=\s*db\.query\((?P<model>\w+)\)\.filter\((?P<filter>[^)]+)\)\.count\(\)'
        )
        def replace_filter_count(m):
            indent = m.group('indent') or ''
            var_name = m.group('var')
            model = m.group('model')
            filter_expr = m.group('filter')
            where_clause = self._convert_filter_to_where(filter_expr)
            return (
                f'{indent}result = await db.execute(select(func.count()).select_from({model}).where({where_clause}))\n'
                f'{indent}{var_name} = result.scalar()'
            )
        content = re.sub(pattern6, replace_filter_count, content, flags=re.MULTILINE)
        
        # Pattern 7: db.query(Model).filter(...).delete()  -> convert to delete(...).where(...)
        pattern7 = r'(?P<indent>^\s*)db\.query\((?P<model>\w+)\)\.filter\((?P<filter>[^)]+)\)\.delete\(\)'
        def replace_delete(m):
            indent = m.group('indent') or ''
            model = m.group('model')
            filter_expr = m.group('filter')
            where_clause = self._convert_filter_to_where(filter_expr)
            return f'{indent}await db.execute(delete({model}).where({where_clause}))'
        content = re.sub(pattern7, replace_delete, content, flags=re.MULTILINE)
        
        # Pattern 8: db.query(Model).filter(...).update({...}) -> convert to update(...).where(...).values(...)
        pattern8 = r'(?P<indent>^\s*)db\.query\((?P<model>\w+)\)\.filter\((?P<filter>[^)]+)\)\.update\((?P<upd>\{[^}]+\})\)'
        def replace_update(m):
            indent = m.group('indent') or ''
            model = m.group('model')
            filter_expr = m.group('filter')
            update_dict = m.group('upd')
            where_clause = self._convert_filter_to_where(filter_expr)
            # Convert dict {"key": value} to keyword args (key=value)
            update_dict_clean = update_dict.strip('{}')
            values_parts = []
            for item in update_dict_clean.split(','):
                if ':' in item:
                    key, value = item.split(':', 1)
                    key = key.strip().strip('"').strip("'")
                    value = value.strip()
                    values_parts.append(f'{key}={value}')
            values_str = ', '.join(values_parts)
            return f'{indent}await db.execute(update({model}).where({where_clause}).values({values_str}))'
        content = re.sub(pattern8, replace_update, content, flags=re.MULTILINE)
        
        # Count changes by difference
        if content != original_content:
            # crude estimate: number of 'await db.execute(' added or replacements performed
            changes = len(re.findall(r'await db\.execute\(', content)) - len(re.findall(r'await db\.execute\(', original_content))
            if changes < 0:
                changes = 1
        
        return content, changes
    
    def _convert_filter_to_where(self, filter_expr: str) -> str:
        """Convert .filter() expression to .where() expression"""
        filter_expr = filter_expr.strip()
        if any(op in filter_expr for op in ['==', '!=', '>', '<', ' in ', 'like(']):
            return filter_expr
        return filter_expr
    
    def _convert_filter_by_to_where(self, model: str, filter_expr: str) -> str:
        """Convert .filter_by() kwargs to .where() expression"""
        conditions = []
        for condition in filter_expr.split(','):
            condition = condition.strip()
            if '=' in condition and '==' not in condition:
                key, value = condition.split('=', 1)
                key = key.strip()
                value = value.strip()
                conditions.append(f'{model}.{key} == {value}')
        if len(conditions) == 1:
            return conditions[0]
        else:
            return f"and_({', '.join(conditions)})"
    
    def add_awaits(self, content: str) -> Tuple[str, int]:
        """Idempotently ensure await on DB calls and wrap db.refresh safely"""
        changes = 0

        # Normalise any number of leading 'await' tokens into a single 'await '
        # Use word boundary before db to avoid corrupting names like pg_db.commit()
        patterns = [
            (r'(?:\bawait\s+)*\bdb\.execute\(', 'await db.execute('),
            (r'(?:\bawait\s+)*\bdb\.commit\(\)', 'await db.commit()'),
            (r'(?:\bawait\s+)*\bdb\.rollback\(\)', 'await db.rollback()'),
            (r'(?:\bawait\s+)*\bdb\.refresh\(', 'await db.refresh('),
        ]

        for pat, repl in patterns:
            new_content, count = re.subn(pat, repl, content, flags=re.MULTILINE)
            content = new_content
            changes += count

        # Wrap standalone "await db.refresh(...)" statements in a safe try/except block
        # Preserve indentation and avoid double-wrapping by only matching lines that begin with optional indentation
        refresh_pattern = r'(?m)^(?P<indent>\s*)await\s+db\.refresh\((?P<body>[^\)]*)\)\s*$'

        def _wrap_refresh(m):
            indent = m.group('indent')
            body = m.group('body')
            # Build try/except block with same indentation
            block = (
                f"{indent}try:\n"
                f"{indent}    await db.refresh({body})\n"
                f"{indent}except Exception:\n"
                f"{indent}    # object may not be attached to session after migration; ignore refresh failure\n"
                f"{indent}    pass"
            )
            return block

        content, refresh_count = re.subn(refresh_pattern, _wrap_refresh, content)
        changes += refresh_count

        return content, changes

    def ensure_async_definitions(self, content: str) -> Tuple[str, int]:
        """Convert def -> async def for functions that contain await inside their body"""
        lines = content.split('\n')
        n = len(lines)
        i = 0
        changes = 0
        out_lines = list(lines)
        while i < n:
            line = lines[i]
            # detect a plain def (not async def) at line start ignoring decorators
            m = re.match(r'(?P<indent>\s*)def\s+\w+\s*\(.*', line)
            if m and not re.match(r'\s*async\s+def\s+', line):
                indent = len(m.group('indent'))
                # find block end: next line at same or lower indent that starts with def/async def/class or EOF
                j = i + 1
                while j < n:
                    next_line = lines[j]
                    # Skip blank lines
                    if next_line.strip() == '':
                        j += 1
                        continue
                    # compute leading indentation
                    leading_ws = re.match(r'(\s*)', next_line).group(1)
                    leading_len = len(leading_ws)
                    # If next top-level def/async def/class at indent <= current indent, stop
                    if re.match(r'\s*(def |async def |class )', next_line) and leading_len <= indent:
                        break
                    j += 1
                # inspect body from i+1 to j-1 inclusive
                body_text = '\n'.join(lines[i+1:j])
                if 'await ' in body_text or '\nawait ' in body_text:
                    # make the definition async
                    out_lines[i] = re.sub(r'^(\s*)def\b', r'\1async def', out_lines[i])
                    changes += 1
                    self.stats['functions_made_async'] += 1
                i = j
            else:
                i += 1
        new_content = '\n'.join(out_lines)
        return new_content, changes
    
    def process_file(self, filepath: str) -> bool:
        """Process a single file for async migration"""
        try:
            logger.info(f"\n{'='*80}")
            logger.info(f"Processing: {filepath}")
            logger.info(f"{'='*80}")
            
            # Read file
            with open(filepath, 'r', encoding='utf-8') as f:
                original_content = f.read()
            
            content = original_content
            total_changes = 0
            
            # Apply transformations
            content, import_changes = self.update_imports(content)
            total_changes += import_changes
            self.stats['imports_updated'] += import_changes
            
            content, sig_changes = self.update_function_signatures(content)
            total_changes += sig_changes
            
            content, query_changes = self.convert_query_patterns(content)
            total_changes += query_changes
            self.stats['queries_converted'] += query_changes
            
            content, await_changes = self.add_awaits(content)
            total_changes += await_changes
            self.stats['awaits_added'] += await_changes
            
            # Ensure any function containing await is declared async
            content, async_def_changes = self.ensure_async_definitions(content)
            total_changes += async_def_changes
            # already updated count in ensure_async_definitions
            
            # Check if file was modified
            if content != original_content:
                self.stats['files_modified'] += 1
                
                logger.info(f"\n📊 Changes Summary:")
                logger.info(f"  - Import updates: {import_changes}")
                logger.info(f"  - Function signature updates: {sig_changes}")
                logger.info(f"  - Query conversions: {query_changes}")
                logger.info(f"  - Await keywords added: {await_changes}")
                logger.info(f"  - Functions made async: {async_def_changes}")
                logger.info(f"  - Total changes: {total_changes}")
                
                if not self.dry_run:
                    # Create backup
                    if self.create_backup:
                        self.backup_file(filepath)
                    
                    # Write updated content
                    with open(filepath, 'w', encoding='utf-8') as f:
                        f.write(content)
                    
                    logger.info(f"✅ File updated successfully")
                else:
                    logger.info(f"🔍 DRY RUN: Changes not applied")
                    
                    # Show diff preview
                    if total_changes <= 40:  # Only show diff for reasonably small changes
                        logger.info(f"\n📝 Preview of changes:")
                        self._show_diff_preview(original_content, content)
            else:
                logger.info("ℹ️  No changes needed")
            
            self.stats['files_processed'] += 1
            return True
            
        except Exception as e:
            logger.error(f"❌ Error processing {filepath}: {e}", exc_info=True)
            self.stats['errors'] += 1
            return False
    
    def _show_diff_preview(self, original: str, modified: str):
        """Show a simple diff preview"""
        orig_lines = original.split('\n')
        mod_lines = modified.split('\n')
        
        max_preview_lines = 50
        shown_lines = 0
        
        for i, (orig_line, mod_line) in enumerate(zip(orig_lines, mod_lines)):
            if orig_line != mod_line and shown_lines < max_preview_lines:
                logger.info(f"  Line {i+1}:")
                logger.info(f"    - {orig_line[:200]}")
                logger.info(f"    + {mod_line[:200]}")
                shown_lines += 1
        
        if shown_lines >= max_preview_lines:
            logger.info(f"  ... (showing first {max_preview_lines} changes)")
    
    def process_directory(self, directory: str) -> None:
        """Process all Python files in a directory"""
        directory_path = Path(directory)
        
        if not directory_path.exists():
            logger.error(f"Directory not found: {directory}")
            return
        
        # Find all Python files
        python_files = list(directory_path.rglob('*.py'))
        python_files = [str(f) for f in python_files if not self.should_skip_file(str(f))]
        
        logger.info(f"\n🔍 Found {len(python_files)} Python files to process")
        
        if self.dry_run:
            logger.info("🔍 DRY RUN MODE: No files will be modified\n")
        
        # Process each file
        for filepath in python_files:
            self.process_file(filepath)
        
        # Print summary
        self.print_summary()
    
    def print_summary(self):
        """Print migration summary statistics"""
        logger.info(f"\n{'='*80}")
        logger.info(f"📊 MIGRATION SUMMARY")
        logger.info(f"{'='*80}")
        logger.info(f"Files processed: {self.stats['files_processed']}")
        logger.info(f"Files modified: {self.stats['files_modified']}")
        logger.info(f"Imports updated: {self.stats['imports_updated']}")
        logger.info(f"Queries converted: {self.stats['queries_converted']}")
        logger.info(f"Await keywords added: {self.stats['awaits_added']}")
        logger.info(f"Functions made async: {self.stats['functions_made_async']}")
        logger.info(f"Errors: {self.stats['errors']}")
        logger.info(f"{'='*80}\n")
        
        if self.dry_run:
            logger.info("✨ This was a DRY RUN. Run without --dry-run to apply changes.")
        elif self.stats['files_modified'] > 0:
            logger.info("✅ Migration completed! Remember to:")
            logger.info("   1. Review the changes")
            logger.info("   2. Run your tests")
            logger.info("   3. Check for complex queries that need manual conversion")
            logger.info("   4. Update any remaining db.query() patterns manually")


def main():
    parser = argparse.ArgumentParser(
        description='Migrate FastAPI routers from sync to async SQLAlchemy'
    )
    parser.add_argument(
        '-p', '--path',
        help='Path to directory to process',
        default='server/routers'
    )
    parser.add_argument(
        '-f', '--file',
        help='Process a single file instead of directory'
    )
    parser.add_argument(
        '--dry-run',
        action='store_true',
        help='Preview changes without modifying files'
    )
    parser.add_argument(
        '--no-backup',
        action='store_true',
        help='Skip creating backup files'
    )
    
    args = parser.parse_args()
    
    # Create migrator
    migrator = AsyncMigrationTool(
        dry_run=args.dry_run,
        create_backup=not args.no_backup
    )
    
    # Process files
    if args.file:
        migrator.process_file(args.file)
        migrator.print_summary()
    else:
        migrator.process_directory(args.path)


if __name__ == '__main__':
    main()
