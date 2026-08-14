import { Adversary } from "@/components/Adversary";
import { Claims } from "@/components/Claims";
import { Gate } from "@/components/Gate";
import { LpPanel } from "@/components/LpPanel";
import { Masthead } from "@/components/Masthead";
import { Playback } from "@/components/Playback";
import { Receipt } from "@/components/Receipt";
import { Settlement } from "@/components/Settlement";

export function App() {
  return (
    <div className="min-h-[100dvh] bg-table text-ink">
      <div className="instrument">
        <Masthead />
        <Playback />
        <div className="grid lg:grid-cols-12 lg:gap-px lg:bg-rule">
          <div className="order-2 lg:order-1 lg:col-span-5 lg:min-h-full">
            <Gate />
          </div>
          <div className="order-1 lg:order-2 lg:col-span-7 lg:min-h-full">
            <Receipt />
          </div>
        </div>
        <div className="grid lg:grid-cols-12 lg:gap-px lg:bg-rule">
          <div className="lg:col-span-7 lg:min-h-full">
            <Settlement />
          </div>
          <div className="lg:col-span-5 lg:min-h-full">
            <LpPanel />
          </div>
        </div>
        <Adversary />
        <Claims />
      </div>
    </div>
  );
}
