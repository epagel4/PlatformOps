// Teste de estresse que QUEIMA o orçamento de latência do payment-service (SLO: 99% < 300 ms).
// Capacidade medida: ~33 transferências/s por pod (docs/capacity.md), HPA até 3 pods → ~100/s.
// A rampa passa de 2x a capacidade e se mantém lá: a fila cresce, o p99 sai de 300 ms e o burn rate de 5m/1h
// ultrapassa 14,4x (page). Sem threshold de falha: aqui o "resultado" é o alerta, não o k6.
// k6 run --insecure-skip-tls-verify loadtest/k6/slo-burn.js
import http from 'k6/http';
import { check } from 'k6';
import { uuidv4 } from 'https://jslib.k6.io/k6-utils/1.4.0/index.js';

const BASE = __ENV.BASE || 'https://payment.platformops.localhost/api/v1';
const json = () => ({ headers: { 'Content-Type': 'application/json', 'Idempotency-Key': uuidv4() }, timeout: '10s' });

export const options = {
  scenarios: {
    burn: {
      executor: 'ramping-arrival-rate', startRate: 20, timeUnit: '1s', preAllocatedVUs: 100, maxVUs: 400,
      stages: [
        { target: 50, duration: '1m' },                       // dentro da capacidade: SLO saudável
        { target: Number(__ENV.PEAK || 220), duration: '1m' }, // acima da capacidade
        { target: Number(__ENV.PEAK || 220), duration: __ENV.HOLD || '6m' },
        { target: 20, duration: '30s' },
      ],
    },
  },
  summaryTrendStats: ['med', 'p(95)', 'p(99)', 'max'],
};

export function setup() {
  const open = (name) => http.post(`${BASE}/accounts`, JSON.stringify({ holderName: name, holderCpf: '529.982.247-25' }), json()).json('id');
  const a = open('Burn A'), b = open('Burn B');
  check(http.post(`${BASE}/accounts/${a}/deposits`, JSON.stringify({ amount: '100000.00' }), json()), { deposit: (r) => r.status === 201 });
  return { a, b };
}

export default function ({ a, b }) {
  const r = http.post(`${BASE}/transfers`, JSON.stringify({ debtorAccountId: a, creditorAccountId: b, amount: '0.01' }), json());
  check(r, { 'transfer 2xx': (x) => x.status >= 200 && x.status < 300 });
}
