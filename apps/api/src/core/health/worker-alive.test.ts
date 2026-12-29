import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import { describe, expect, it } from 'vitest';

import { isWorkerAlive, markWorkerAlive } from './worker-alive.js';

describe('отметка процесса задач', () => {
  const file = join(mkdtempSync(join(tmpdir(), 'alive-')), 'mark');

  it('нет файла — не жив; свежая отметка — жив; старше пяти минут — завис', () => {
    expect(isWorkerAlive(Date.now(), file)).toBe(false);
    markWorkerAlive(file);
    expect(isWorkerAlive(Date.now(), file)).toBe(true);
    expect(isWorkerAlive(Date.now() + 6 * 60_000, file)).toBe(false);
  });
});
