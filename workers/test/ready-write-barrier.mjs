// Subprocess-only fault injection: hold the real serve.mjs publisher inside
// writeFile after an actual partial write. No timing lottery or copied publisher.
import fs from 'node:fs/promises';
import { syncBuiltinESMExports } from 'node:module';

const writeFile = fs.writeFile;
fs.writeFile = async function (path, data, options) {
  if (String(path).startsWith(process.env.CF_TEST_READY_PATH)) {
    await writeFile(path, '', options);
    for (const bytes of [0, 1]) {
      if (bytes) await writeFile(path, String(data).slice(0, bytes), { ...options, flag: 'w' });
      const resume = new Promise(resolve => process.once('message', resolve));
      process.send({ partialPath: String(path), bytes });
      await resume;
    }
    // The exclusive creation has already occurred. Finish this same file.
    await writeFile(path, data, { ...options, flag: 'w' });
    return;
  }
  return writeFile(path, data, options);
};
syncBuiltinESMExports();
