// Carga constante em transferências para calibrar requests/limits (docs/capacity.md).
// k6 run -e BASE=https://payment.platformops.localhost/api/v1 -e RATE=100 loadtest/k6/payment-calibration.js
import http from 'k6/http';
import { check } from 'k6';
import { uuidv4 } from 'https://jslib.k6.io/k6-utils/1.4.0/index.js';

const BASE = __ENV.BASE || 'https://payment.platformops.localhost/api/v1';
const json = () => ({ headers: { 'Content-Type': 'application/json', 'Idempotency-Key': uuidv4() } });

export const options = {
  scenarios: { transfers: { executor: 'constant-arrival-rate', rate: Number(__ENV.RATE || 100), timeUnit: '1s',
                            duration: __ENV.DURATION || '60s', preAllocatedVUs: 50, maxVUs: 200 } },
  thresholds: { http_req_failed: ['rate<0.01'] },
};

export function setup() {
  const open = (name) => http.post(`${BASE}/accounts`, JSON.stringify({ holderName: name, holderCpf: '529.982.247-25' }), json()).json('id');
  const a = open('Carga A'), b = open('Carga B');
  check(http.post(`${BASE}/accounts/${a}/deposits`, JSON.stringify({ amount: '5000.00' }), json()), { deposit: (r) => r.status === 201 });
  return { a, b };
}

export default function ({ a, b }) {
  const r = http.post(`${BASE}/transfers`, JSON.stringify({ debtorAccountId: a, creditorAccountId: b, amount: '0.01' }), json());
  check(r, { 'transfer 2xx': (x) => x.status >= 200 && x.status < 300 });
}
