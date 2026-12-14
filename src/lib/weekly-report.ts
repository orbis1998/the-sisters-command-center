import { supabase } from "@/lib/supabase-client";
import { weekRangeContaining } from "@/lib/manager-cash";

export type WeeklySaleInput = {
  erp_product_id: string;
  retail_qty: number;
  wholesale_qty: number;
  wholesale_unit_price: number;
};

export function currentReportWeek(at = new Date()) {
  return weekRangeContaining(at);
}

export async function submitWeeklyReport(input: {
  managerId: string;
  locationId: string;
  weekStart: string;
  weekEnd: string;
  observations?: string;
  sales: WeeklySaleInput[];
}) {
  const { data, error } = await supabase.rpc("submit_manager_weekly_report", {
    p_manager_id: input.managerId,
    p_location_id: input.locationId,
    p_week_start: input.weekStart,
    p_week_end: input.weekEnd,
    p_observations: input.observations || null,
    p_sales: input.sales,
  });

  if (error) throw new Error(error.message || "Impossible d'envoyer le rapport");
  return data as string;
}
