// Carga constante no decision-service (FraudGuard) para os experimentos de caos e o SLO de latência (< 50 ms).
// k6 run --insecure-skip-tls-verify -e RATE=50 loadtest/k6/fraud-decisions.js
import http from 'k6/http';
import { check } from 'k6';

const BASE = __ENV.BASE || 'https://fraud.platformops.localhost';
export const options = {
  scenarios: { decisions: { executor: 'constant-arrival-rate', rate: Number(__ENV.RATE || 50), timeUnit: '1s',
                            duration: __ENV.DURATION || '60s', preAllocatedVUs: 30, maxVUs: 200 } },
  summaryTrendStats: ['med', 'p(95)', 'p(99)', 'max'],
};

export default function () {
  const tx = { txId: `k6-${__VU}-${__ITER}`, cardId: `c${__ITER % 500}`, customerId: `u${__ITER % 200}`, amountMinor: 1000 + (__ITER % 90000),
               eventTimeMs: Date.now(), channel: 'ECOMMERCE', deviceId: `d${__VU}` };
  const r = http.post(`${BASE}/v1/decisions`, JSON.stringify(tx), { headers: { 'Content-Type': 'application/json' }, timeout: '5s' });
  check(r, { 'decisão 200': (x) => x.status === 200 });
}
