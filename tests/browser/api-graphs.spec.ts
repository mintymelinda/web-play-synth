import { expect, test } from "@playwright/test";

test("the API browser ADSR and LFO graphs follow their controls", async ({ page }) => {
  await page.goto("/");

  const envelopeGraph = page.locator(".envelope-module").first().locator(".envelope-line");
  const initialEnvelope = await envelopeGraph.getAttribute("d");
  const attack = page.getByRole("slider", { name: "ATTACK" }).first();
  await attack.focus();
  await attack.press("End");
  await expect(envelopeGraph).not.toHaveAttribute("d", initialEnvelope ?? "");

  const initialSustainGraph = await envelopeGraph.getAttribute("d");
  const sustain = page.getByRole("slider", { name: "SUSTAIN" }).first();
  await sustain.focus();
  await sustain.press("End");
  await expect(envelopeGraph).not.toHaveAttribute("d", initialSustainGraph ?? "");

  const lfoGraph = page.locator(".lfo-wave-preview path");
  const initialLfoGraph = await lfoGraph.getAttribute("d");
  await page.locator(".modulation-module select").selectOption("square");
  await expect(lfoGraph).not.toHaveAttribute("d", initialLfoGraph ?? "");

  const squareLfoGraph = await lfoGraph.getAttribute("d");
  const rate = page.getByRole("slider", { name: "RATE" }).last();
  await rate.focus();
  await rate.press("End");
  await expect(lfoGraph).not.toHaveAttribute("d", squareLfoGraph ?? "");
});
