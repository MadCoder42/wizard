import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { describe, it } from 'node:test';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const wizardRoot = path.resolve(__dirname, '..');
const ps1Path = path.join(wizardRoot, 'install.ps1');
const shPath = path.join(wizardRoot, 'install.sh');

const FORBIDDEN_OPSEC_WORDS = ['vasl', 'panel', 'proxy', 'vpn', 'tunnel', 'xray'];

function hasWorkingBash() {
  try {
    const out = execFileSync('bash', ['-c', 'echo bash_ok'], {
      cwd: wizardRoot,
      encoding: 'utf8',
      stdio: ['ignore', 'pipe', 'pipe'],
      timeout: 10000,
    });
    return out.includes('bash_ok');
  } catch {
    return false;
  }
}

/**
 * Extracts word tokens from neutral subdomain wordlist array declarations in
 * PowerShell (@('amber', ...)) or Bash (adjectives=(amber ...)).
 */
function extractWordlistTokens(script, kind) {
  const tokens = [];

  if (kind === 'ps1') {
    const varPattern =
      '\\$(?:script:|local:)?[A-Za-z0-9_]*(?:adj|noun|word|color|nature|neutral|prefix|suffix)[A-Za-z0-9_]*';
    const arrayRegex = new RegExp(`${varPattern}\\s*=\\s*@\\(([\\s\\S]*?)\\)`, 'gi');
    let match;
    while ((match = arrayRegex.exec(script)) !== null) {
      const body = match[1];
      const itemRegex = /['"]([A-Za-z0-9_-]+)['"]/g;
      let itemMatch;
      while ((itemMatch = itemRegex.exec(body)) !== null) {
        tokens.push(itemMatch[1].toLowerCase());
      }
    }

    if (tokens.length === 0) {
      const bareListRegex = new RegExp(
        `${varPattern}\\s*=\\s*((?:['"][A-Za-z0-9_-]+['"]\\s*,\\s*){3,}['"][A-Za-z0-9_-]+['"])`,
        'gi',
      );
      while ((match = bareListRegex.exec(script)) !== null) {
        const itemRegex = /['"]([A-Za-z0-9_-]+)['"]/g;
        let itemMatch;
        while ((itemMatch = itemRegex.exec(match[1])) !== null) {
          tokens.push(itemMatch[1].toLowerCase());
        }
      }
    }
  } else {
    const arrayRegex =
      /\b[A-Za-z0-9_]*(?:adj|noun|word|color|nature|neutral|prefix|suffix)[A-Za-z0-9_]*=\(([\s\S]*?)\)/gi;
    let match;
    while ((match = arrayRegex.exec(script)) !== null) {
      const body = match[1].replace(/#[^\n]*/g, ' ');
      const itemRegex = /['"]?([A-Za-z][A-Za-z0-9_-]*)['"]?/g;
      let itemMatch;
      while ((itemMatch = itemRegex.exec(body)) !== null) {
        tokens.push(itemMatch[1].toLowerCase());
      }
    }
  }

  return tokens;
}

describe('Vasl Wizard Scripts (PowerShell & Bash)', () => {
  const ps1Content = fs.readFileSync(ps1Path, 'utf8');
  const shBuffer = fs.readFileSync(shPath);
  const shContent = shBuffer.toString('utf8');
  const bashAvailable = hasWorkingBash();

  describe('install.ps1 (Windows PowerShell)', () => {
    it(
      'parses cleanly with zero PowerShell AST syntax errors',
      { skip: process.platform !== 'win32' },
      () => {
        const escapedPath = ps1Path.replace(/'/g, "''");
        const parseCommand = [
          '$tokens = $null;',
          '$errors = $null;',
          `[void][System.Management.Automation.Language.Parser]::ParseFile('${escapedPath}', [ref]$tokens, [ref]$errors);`,
          'if ($errors -and $errors.Count -gt 0) { $errors | ForEach-Object { [Console]::Error.WriteLine($_.ToString()) }; exit 1 }',
          'Write-Output "AST_OK"',
        ].join(' ');

        const output = execFileSync('powershell', ['-NoProfile', '-Command', parseCommand], {
          cwd: wizardRoot,
          encoding: 'utf8',
          timeout: 20000,
        });
        assert.match(output, /AST_OK/);
      },
    );

    it(
      'executes -Help -NoAnimation cleanly with exit code 0 and documents Vasl Wizard & -Version without -Repo',
      { skip: process.platform !== 'win32' },
      () => {
        const output = execFileSync(
          'powershell',
          ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ps1Path, '-Help', '-NoAnimation'],
          {
            cwd: wizardRoot,
            encoding: 'utf8',
            timeout: 20000,
          },
        );
        assert.match(output, /Vasl Wizard/i);
        assert.ok(output.includes('-Version'), 'Help output should document -Version');
        assert.equal(output.includes('-Repo'), false, 'Help output must not include -Repo');
      },
    );

    it('declares hardcoded GITHUB_REPO without -Repo flag/prompt and guarantees finally cleanup', () => {
      assert.match(ps1Content, /^\$GITHUB_REPO\s*=\s*(?:"[^"]*"|'[^']*')/m);
      assert.doesNotMatch(ps1Content, /DEFAULT_GITHUB_REPO/);
      assert.doesNotMatch(ps1Content, /-Repo\b/);
      assert.match(ps1Content, /\bfinally\b/i);
      assert.match(ps1Content, /\bRemove-Item\b/i);
    });
  });

  describe('install.sh (Linux / macOS Bash)', () => {
    it('starts with #!/usr/bin/env bash, uses pure Unix LF line endings (zero CR), and enables strict mode', () => {
      assert.equal(shContent.startsWith('#!/usr/bin/env bash\n'), true);
      assert.equal(shBuffer.includes(0x0d), false, 'install.sh must contain zero CR (\\r) bytes');
      assert.equal(shContent.includes('\r'), false);
      assert.match(shContent, /^\s*set\s+-euo\s+pipefail\b/m);
    });

    it('passes bash -n syntax validation', { skip: !bashAvailable }, () => {
      execFileSync('bash', ['-n', 'install.sh'], {
        cwd: wizardRoot,
        encoding: 'utf8',
        timeout: 15000,
      });
    });

    it('declares hardcoded GITHUB_REPO without --repo flag/prompt and guarantees trap cleanup', () => {
      assert.match(
        shContent,
        /^\s*(?:readonly\s+)?GITHUB_REPO=(?:"[^"]*"|'[^']*')\s*(?:#.*)?$/m,
      );
      assert.doesNotMatch(shContent, /DEFAULT_GITHUB_REPO/);
      assert.doesNotMatch(shContent, /--repo\b/);
      assert.match(shContent, /\btrap\b/);
      assert.match(shContent, /\brm\s+-rf\b/);
    });
  });

  describe('Interactive TTY & pipeline safety', () => {
    it('uses Start-Process -NoNewWindow -Wait -PassThru in Invoke-WranglerInteractive and avoids piped deploy calls', () => {
      const fnMatch = ps1Content.match(
        /function\s+Invoke-WranglerInteractive\s*\{[\s\S]*?\n\}/,
      );
      assert.ok(fnMatch, 'Invoke-WranglerInteractive function must exist');
      assert.match(
        fnMatch[0],
        /Start-Process\b[\s\S]*?-NoNewWindow\s+-Wait\s+-PassThru/,
        'Invoke-WranglerInteractive must use Start-Process -NoNewWindow -Wait -PassThru to preserve interactive TTY and clean exit code',
      );
      assert.doesNotMatch(
        ps1Content,
        /Invoke-WranglerStream\s+-Arguments\s+@\(\s*"(?:pages|deploy)"/,
        'install.ps1 must not pipe wrangler deploy / pages deploy through Invoke-WranglerStream',
      );
      assert.doesNotMatch(
        shContent,
        /run_wrangler\s+(?:pages\s+)?deploy[^\n]*\|\s*tee\b/,
        'install.sh must not pipe wrangler deploy / pages deploy into tee (breaks interactive TTY)',
      );
    });
  });

  describe('Grouped Main Menu (Install & Update submenus)', () => {
    it('install.ps1 groups Install and Update in Main Menu with Worker & Pages submenus', () => {
      const mainMenuMatch = ps1Content.match(/function\s+Show-MainMenu\s*\{[\s\S]*?\n\}/);
      assert.ok(mainMenuMatch, 'Show-MainMenu must exist in install.ps1');
      assert.match(mainMenuMatch[0], /\] Install"/);
      assert.match(mainMenuMatch[0], /\] Update"/);

      const installSub = ps1Content.match(/function\s+Invoke-InstallSubmenu\s*\{[\s\S]*?\n\}/);
      assert.ok(installSub, 'Invoke-InstallSubmenu must exist in install.ps1');
      assert.match(installSub[0], /\] Worker"/);
      assert.match(installSub[0], /\] Pages"/);

      const updateSub = ps1Content.match(/function\s+Invoke-UpdateSubmenu\s*\{[\s\S]*?\n\}/);
      assert.ok(updateSub, 'Invoke-UpdateSubmenu must exist in install.ps1');
      assert.match(updateSub[0], /\] Worker"/);
      assert.match(updateSub[0], /\] Pages"/);
    });

    it('install.sh groups Install and Update in Main Menu with Worker & Pages submenus', () => {
      const mainMenuMatch = shContent.match(/show_main_menu\(\)\s*\{[\s\S]*?\n\}/);
      assert.ok(mainMenuMatch, 'show_main_menu must exist in install.sh');
      assert.match(mainMenuMatch[0], /1\)%s Install\\n/);
      assert.match(mainMenuMatch[0], /2\)%s Update\\n/);

      const installSub = shContent.match(/menu_install\(\)\s*\{[\s\S]*?\n\}/);
      assert.ok(installSub, 'menu_install must exist in install.sh');
      assert.match(installSub[0], /1\)%s Worker\\n/);
      assert.match(installSub[0], /2\)%s Pages\\n/);

      const updateSub = shContent.match(/menu_update\(\)\s*\{[\s\S]*?\n\}/);
      assert.ok(updateSub, 'menu_update must exist in install.sh');
      assert.match(updateSub[0], /1\)%s Worker\\n/);
      assert.match(updateSub[0], /2\)%s Pages\\n/);
    });
  });

  describe('Shared security, OpSec, and feature invariants', () => {
    const scripts = [
      { name: 'install.ps1', kind: 'ps1', content: ps1Content },
      { name: 'install.sh', kind: 'sh', content: shContent },
    ];

    for (const { name, kind, content } of scripts) {
      it(`${name} includes Vasl Wizard branding, PANEL_KV, nodejs_compat, 2025-01-15, SHA256SUMS.txt, and --keep-vars`, () => {
        assert.match(content, /Vasl Wizard/i);
        assert.ok(content.includes('PANEL_KV'), `${name} must reference PANEL_KV`);
        assert.ok(content.includes('nodejs_compat'), `${name} must configure nodejs_compat`);
        assert.ok(content.includes('2025-01-15'), `${name} must configure compatibility_date 2025-01-15`);
        assert.ok(content.includes('SHA256SUMS.txt'), `${name} must verify SHA256SUMS.txt`);
        assert.ok(content.includes('--keep-vars'), `${name} must pass --keep-vars on Worker update`);
      });

      it(`${name} displays final /panel (or custom panelPath) URL`, () => {
        assert.match(
          content,
          /(\/panel\b|\/\$(?:\{|\()?[A-Za-z0-9_]*panel[A-Za-z0-9_]*path[A-Za-z0-9_]*(?:\}|\))?|\{0\}\/\{1\}[\s\S]{0,60}panel[_]?path)/i,
        );
      });

      it(`${name} neutral random subdomain wordlists contain zero forbidden OpSec tokens`, () => {
        const words = extractWordlistTokens(content, kind);
        assert.ok(
          words.length >= 10,
          `Expected at least 10 neutral wordlist tokens in ${name}, found ${words.length}`,
        );

        const offending = words.filter((word) =>
          FORBIDDEN_OPSEC_WORDS.some((forbidden) => word.includes(forbidden)),
        );
        assert.deepEqual(offending, [], `Forbidden OpSec words found in ${name}: ${offending.join(', ')}`);
      });
    }
  });
});
