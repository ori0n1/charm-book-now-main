import { createFileRoute } from "@tanstack/react-router";
import { SegmentGrowthPage, segmentHead } from "@/components/landing/segment-growth";
import { getSegmentGrowth } from "@/lib/segment-growth";

const segment = getSegmentGrowth("/software-saloes-beleza");
export const Route = createFileRoute("/software-saloes-beleza")({
  head: () => segmentHead(segment),
  component: () => <SegmentGrowthPage segment={segment} />,
});
