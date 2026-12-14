/* md5tool.c - same method as md5tool.py (Tina's md5tool), for speed. */
#include <dirent.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
static const char PAD[64] = "j8f#@dfjoSFDJ(JTOEfg5d4f2g57fd5g2fxg43wtgrdsoidsoifjwe98fjdsozjf";
static const uint32_t K[64]={
0xd76aa478,0xe8c7b756,0x242070db,0xc1bdceee,0xf57c0faf,0x4787c62a,0xa8304613,0xfd469501,
0x698098d8,0x8b44f7af,0xffff5bb1,0x895cd7be,0x6b901122,0xfd987193,0xa679438e,0x49b40821,
0xf61e2562,0xc040b340,0x265e5a51,0xe9b6c7aa,0xd62f105d,0x02441453,0xd8a1e681,0xe7d3fbc8,
0x21e1cde6,0xc33707d6,0xf4d50d87,0x455a14ed,0xa9e3e905,0xfcefa3f8,0x676f02d9,0x8d2a4c8a,
0xfffa3942,0x8771f681,0x6d9d6122,0xfde5380c,0xa4beea44,0x4bdecfa9,0xf6bb4b60,0xbebfbc70,
0x289b7ec6,0xeaa127fa,0xd4ef3085,0x04881d05,0xd9d4d039,0xe6db99e5,0x1fa27cf8,0xc4ac5665,
0xf4292244,0x432aff97,0xab9423a7,0xfc93a039,0x655b59c3,0x8f0ccc92,0xffeff47d,0x85845dd1,
0x6fa87e4f,0xfe2ce6e0,0xa3014314,0x4e0811a1,0xf7537e82,0xbd3af235,0x2ad7d2bb,0xeb86d391};
static const int S[64]={7,12,17,22,7,12,17,22,7,12,17,22,7,12,17,22,5,9,14,20,5,9,14,20,5,9,14,20,5,9,14,20,
4,11,16,23,4,11,16,23,4,11,16,23,4,11,16,23,6,10,15,21,6,10,15,21,6,10,15,21,6,10,15,21};
typedef struct{uint32_t s[4];uint64_t n;unsigned char b[64];}C;
static void blk(C*c,const unsigned char*p){uint32_t m[16],a=c->s[0],b=c->s[1],cc=c->s[2],d=c->s[3];
 for(int i=0;i<16;i++)m[i]=p[4*i]|p[4*i+1]<<8|p[4*i+2]<<16|(uint32_t)p[4*i+3]<<24;
 for(int i=0;i<64;i++){uint32_t f;int g;
  if(i<16){f=(b&cc)|(~b&d);g=i;}else if(i<32){f=(d&b)|(~d&cc);g=(5*i+1)%16;}
  else if(i<48){f=b^cc^d;g=(3*i+5)%16;}else{f=cc^(b|~d);g=(7*i)%16;}
  f=f+a+K[i]+m[g];a=d;d=cc;cc=b;b=b+((f<<S[i])|(f>>(32-S[i])));}
 c->s[0]+=a;c->s[1]+=b;c->s[2]+=cc;c->s[3]+=d;}
static void upd(C*c,const void*v,size_t l){const unsigned char*p=v;size_t i=c->n%64;c->n+=l;
 while(l){size_t t=64-i<l?64-i:l;memcpy(c->b+i,p,t);i+=t;p+=t;l-=t;if(i==64){blk(c,c->b);i=0;}}}
static void walk(const char*path,C*c){struct dirent**nl;int n=scandir(path,&nl,NULL,alphasort);
 if(n<0){perror(path);exit(1);}
 for(int i=0;i<n;i++){const char*nm=nl[i]->d_name;char full[4096];
  snprintf(full,sizeof full,"%s/%s",path,nm);struct stat st;lstat(full,&st);
  if(S_ISDIR(st.st_mode)){ if(strcmp(nm,".")&&strcmp(nm,"..")){upd(c,"Jump In0x78",11);walk(full,c);upd(c,nm,strlen(nm));}}
  else{upd(c,"Read Fi0x90",11);upd(c,nm,strlen(nm));FILE*f=fopen(full,"rb");
   if(!f){perror(full);exit(1);}unsigned char buf[65536];size_t r;
   while((r=fread(buf,1,sizeof buf,f))>0)upd(c,buf,r);fclose(f);}
  free(nl[i]);}
 free(nl);upd(c,"JumpOut0x89",11);}
int main(int argc,char**argv){if(argc!=2){fprintf(stderr,"Usage: %s <dir>\n",argv[0]);return 1;}
 C c={{0x67452301,0xefcdab89,0x98badcfe,0x10325476},0,{0}};walk(argv[1],&c);
 uint64_t bits=c.n*8;size_t idx=c.n%64,pl=idx<56?56-idx:120-idx;upd(&c,PAD,pl);
 unsigned char lb[8];for(int i=0;i<8;i++)lb[i]=bits>>(8*i);upd(&c,lb,8);
 for(int i=0;i<4;i++)for(int j=0;j<4;j++)printf("%02x",(c.s[i]>>(8*j))&255);printf("\n");return 0;}
