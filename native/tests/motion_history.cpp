// SPDX-License-Identifier: MIT
#include "../overlay/platform/nx/nx_motion_core.h"
#include <iostream>
#include <limits>
#include <vector>
using namespace NXMotionCore;
struct Fixture : Driver {
 bool connected = true;
 std::vector<Sample> left, right;
 int starts = 0, stops = 0;
 Topology topology(int id) override {
  Topology t;
  if (id == 0 && connected) { t.style=Style::JOY_DUAL; t.connected=t.left_connected=t.right_connected=true; }
  return t;
 }
 uint32_t get_handles(int, Style, uint32_t *out, int n) override { for(int i=0;i<n;i++) out[i]=i+1; return 0; }
 uint32_t start(uint32_t) override { ++starts; return 0; }
 uint32_t stop(uint32_t) override { ++stops; return 0; }
 size_t read(uint32_t h, Sample *out, size_t capacity) override {
  auto &v=h==1?left:right;
  const size_t n=std::min(capacity,v.size());
  for(size_t i=0;i<n;i++) out[i]=v[i];
  return n;
 }
};
Sample sample(uint64_t n) {
 Sample s; s.sampling_number=n; s.delta_time=5000000; s.connected=true;
 s.acceleration[1]=1; s.direction[0]=s.direction[4]=s.direction[8]=1; s.angle[0]=float(n)*0.001f;
 return s;
}
int main() {
 int checks=0; std::vector<std::string> failures;
 auto check=[&](bool ok, const char *message){++checks;if(!ok) failures.emplace_back(message);};
 Fixture f; Manager m(f);
 f.left={sample(3),sample(1),sample(2)};f.right={sample(2),sample(1)};m.update(10);
 const Sensor &l=m.get_pad(0).sensors[0], &r=m.get_pad(0).sensors[1];
 check(l.fresh(10)&&r.fresh(10),"both sides require progressing valid samples");
 check(l.read_count==3&&l.history_count==2&&l.history[0].sampling_number==2&&l.history[1].sampling_number==3,"bounded out-of-order input becomes chronological history");
 check(l.sample.sampling_number==3&&l.accepted_samples==2,"latest state and per-sample accepted count");
 const auto accepted=l.accepted_samples; m.update(20);
 check(!l.new_sample&&l.history_count==0&&l.accepted_samples==accepted,"repeated ring is never consumed twice");
 check(l.age_ms(20)==10&&l.duplicate_samples==3,"duplicates do not refresh age");
 f.left={sample(6),sample(5),sample(4),sample(3),sample(3)};m.update(30);
 check(l.history_count==3&&l.history[0].sampling_number==4&&l.history[2].sampling_number==6,"overlapping batches preserve all new entries");
 check(l.missing_samples==0,"overlap is not a history gap");
 f.left={sample(10),sample(9)};m.update(40);
 check(l.missing_samples==2&&l.history_count==2,"overflow counts exact missing sequence entries");
 check(r.sampling_number==2&&r.accepted_samples==1,"left stream does not alter right");
 const auto generation=l.generation;
 auto bad=sample(12);bad.angle[1]=std::numeric_limits<float>::quiet_NaN();
 f.left={sample(14),sample(13),bad,sample(11)};m.update(50);
 check(l.generation>generation&&l.sample.sampling_number==14,"invalid middle sample starts a new generation");
 check(l.history_count==1&&l.history[0].sampling_number==14,"pre-fault history never leaks into recovered epoch");
 const auto recovered_generation=l.generation;m.update(60);
 check(l.generation==recovered_generation&&l.history_count==0,"old invalid ring entries cannot trigger repeated resets");
 auto disconnected=sample(15);disconnected.connected=false;f.left={disconnected,sample(14)};m.update(70);
 check(!l.fresh(70)&&l.history_count==0&&l.fault==Fault::SENSOR_DISCONNECTED,"disconnect invalidates all usable history");
 const auto disconnected_generation=l.generation;m.update(80);
 check(l.generation==disconnected_generation,"same disconnected record does not reset repeatedly");
 f.left={sample(17),sample(16),disconnected};m.update(90);
 check(l.fresh(90)&&l.history_count==1&&l.sample.sampling_number==17,"recover only from new progressing records");
 const auto before_regression=l.generation;f.left={sample(2),sample(1)};m.update(100);
 check(l.generation>before_regression&&l.sampling_number==2&&l.history_count==1,"counter regression starts fresh epoch");
 f.left.clear();m.update(700);check(!l.fresh(700)&&l.history_count==0,"empty poll cannot keep stale history valid");
 f.connected=false;m.update(710);check(f.stops==2&&m.get_pad(0).sensor_count==0,"topology loss stops each handle");
 f.connected=true;f.left={sample(102),sample(101)};m.update(720);
 check(m.get_pad(0).sensors[0].fresh(720),"reconnect reads an independent new epoch");
 m.shutdown();check(f.stops==4,"shutdown stops reconnected handles exactly once");m.shutdown();check(f.stops==4,"shutdown is idempotent");
 std::cout<<"MOTION_HISTORY_NATIVE_RESULT {\"checks\":"<<checks<<",\"failures\":[";
 for(size_t i=0;i<failures.size();i++)std::cout<<(i?",":"")<<'"'<<failures[i]<<'"';
 std::cout<<"],\"hardware_verified\":false}\n";return failures.empty()?0:1;
}
