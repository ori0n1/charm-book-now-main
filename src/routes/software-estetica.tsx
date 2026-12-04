import { createFileRoute } from "@tanstack/react-router";
import { SegmentGrowthPage, segmentHead } from "@/components/landing/segment-growth";
import { getSegmentGrowth } from "@/lib/segment-growth";

const segment = getSegmentGrowth("/software-estetica");
export const Route = createFileRoute("/software-estetica")({
  head: () => segmentHead(segment),
  component: () => <SegmentGrowthPage segment={segment} />,
});
