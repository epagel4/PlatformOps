package com.instapay.payment.adapters.web;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.util.concurrent.ThreadLocalRandom;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

/**
 * Regressão PROPOSITAL para a demo de canary da PlatformOps (nunca vai para o main do InstaPay):
 * simula um release ruim com 25% de 500 e +600 ms de latência nas rotas de API.
 */
@Component
class ReleaseRegressionFilter extends OncePerRequestFilter {
  @Override
  protected boolean shouldNotFilter(HttpServletRequest request) {
    return !request.getRequestURI().startsWith("/api/");
  }

  @Override
  protected void doFilterInternal(HttpServletRequest req, HttpServletResponse res, FilterChain chain)
      throws ServletException, IOException {
    try {
      Thread.sleep(600);
    } catch (InterruptedException e) {
      Thread.currentThread().interrupt();
    }
    if (ThreadLocalRandom.current().nextInt(100) < 25) {
      res.sendError(500, "regressão proposital (demo de canary)");
      return;
    }
    chain.doFilter(req, res);
  }
}
