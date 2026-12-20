// Copies the ABIs the backend uses from out/ into abi/.
import { readFileSync, writeFileSync } from 'node:fs';

for (const name of ['SweepLedger', 'SweepVault', 'SweepToken']) {
  const artifact = JSON.parse(readFileSync(`out/${name}.sol/${name}.json`, 'utf8'));
  writeFileSync(`abi/${name}.json`, JSON.stringify(artifact.abi, null, 2) + '\n');
  console.log(`abi/${name}.json: ${artifact.abi.length} entries`);
}
