// SPDX-License-Identifier: MIT
#include "platform/nx/nx_program_cache_bounds.h"
#include <cstdio>
#include <vector>
#include <cstdlib>
struct Reader {
 std::vector<uint8_t> data;
 uint64_t pos = 0, virtual_size = 0;
 uint64_t get_length() const { return virtual_size ? virtual_size : data.size(); }
 uint64_t get_position() const { return pos; }
 void seek(uint64_t p) { pos = p; }
 uint32_t get_32() { uint32_t v=0; for (unsigned i=0;i<4;++i) { if(pos<data.size()) v|=uint32_t(data[pos])<<(i*8); ++pos; } return v; }
 uint64_t get_64() { uint64_t v=get_32(); return v|(uint64_t(get_32())<<32); }
};
void put(std::vector<uint8_t>& b,uint32_t v) { for(unsigned i=0;i<4;++i)b.push_back(v>>(i*8)); }
void set(std::vector<uint8_t>& b,size_t p,uint32_t v) { for(unsigned i=0;i<4;++i)b[p+i]=v>>(i*8); }
unsigned checks=0, failures=0;
void check(bool ok) { ++checks; if(!ok)++failures; }
bool valid(std::vector<uint8_t> b,int variants=2) { Reader r{b}; return nx_program_cache_bounds(&r,variants); }
int main() {
 std::vector<uint8_t> b;
 put(b,0x43534c47);put(b,3);put(b,2); // header/version/variant count
 put(b,1);put(b,0);put(b,0);put(b,4);put(b,1);put(b,0x12345678); // one binary
 put(b,0); // empty variant
 check(valid(b));
 for(size_t n=0;n<b.size();++n)check(!valid({b.begin(),b.begin()+n}));
 auto bad=b;bad.push_back(0);check(!valid(bad));
 for(size_t pos:{size_t(0),size_t(4),size_t(8),size_t(12),size_t(24)}) { bad=b;set(bad,pos,0xffffffff);check(!valid(bad)); }
 bad=b;set(bad,12,1025);check(!valid(bad));
 check(!valid(b,3));
 Reader huge{b};huge.virtual_size=32ULL*1024*1024+1;check(!nx_program_cache_bounds(&huge,2));
 std::vector<uint8_t> empty;put(empty,0x43534c47);put(empty,3);put(empty,2);put(empty,0);put(empty,0);check(valid(empty));
 std::vector<uint8_t> zero;put(zero,0x43534c47);put(zero,3);put(zero,2);put(zero,1);put(zero,0);put(zero,0);put(zero,0);put(zero,0);check(valid(zero));
 std::printf("PROGRAM_CACHE_BOUNDS_RESULT {\"checks\":%u,\"failures\":%u}\n",checks,failures);
 return failures?EXIT_FAILURE:EXIT_SUCCESS;
}
