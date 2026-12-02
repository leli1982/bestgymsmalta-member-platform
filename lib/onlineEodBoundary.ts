import { calculateEndOfDayTotals } from "./endOfDayCore.ts";
import type { EndOfDayPaymentRow, EndOfDayBarItem, EndOfDayExpense } from "./endOfDayCore.ts";
import { onlineCompletionSection } from "./onlineOnboardingCore.ts";
import type { OnlineCompletion } from "./onlineOnboardingCore.ts";

// Integration boundary only. The original financial calculator is unchanged.
// Fetch reception payments and redeemed online snapshots from separate sources.
export function buildEodWithOnlineSection(
  payments: readonly (EndOfDayPaymentRow & { applicationSource?: string | null })[],
  barItems: EndOfDayBarItem[],
  expenses: EndOfDayExpense[],
  completed: readonly OnlineCompletion[],
) {
  const ordinaryPayments = payments.filter(row => row.applicationSource !== "online");
  return { ...calculateEndOfDayTotals(ordinaryPayments, barItems, expenses),
    onlineMemberships: onlineCompletionSection(completed) };
}
