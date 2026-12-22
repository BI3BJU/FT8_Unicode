program ft8u_test
  use ft8u
  implicit none

  integer(1) :: b(200), frames(9, FT8U_MAX_FRAMES), f(9)
  integer :: f2(FT8U_MAX_FRAMES), nframes, crc, ierr, i, n
  integer :: state, textlen
  character(len=256) :: text
  character(len=77) :: c77
  integer :: pass, fail

  pass = 0
  fail = 0

  ! ---------- CRC vector ----------
  b(1:9) = [int(z'31',1), int(z'32',1), int(z'33',1), int(z'34',1), &
            int(z'35',1), int(z'36',1), int(z'37',1), int(z'38',1), int(z'39',1)]
  call check_int('crc8(123456789)=0xF4', crc8_atm(b(1:9), 9), 244)

  ! ---------- pack "A" ----------
  call str2b('A', b, n)
  call ft8u_pack(b, n, frames, f2, nframes, crc, ierr)
  call check_int('A ierr', ierr, FT8U_OK)
  call check_int('A nframes', nframes, 1)
  call check_int('A f2', f2(1), 0)
  call check_int('A byte1', fi(frames(1,1)), 65)
  do i = 2, 8
    call check_int('A pad', fi(frames(i,1)), 0)
  end do
  call check_int('A crc', fi(frames(9,1)), 207)   ! 0xCF
  call ft8u_frame_bits(frames, f2, 1, c77)
  call check_str('A tail bits', c77(73:77), '00110')
  call check_str('A first byte bits', c77(1:8), '01000001')

  ! ---------- pack "Hi" ----------
  call str2b('Hi', b, n)
  call ft8u_pack(b, n, frames, f2, nframes, crc, ierr)
  call check_int('Hi ierr', ierr, FT8U_OK)
  call check_int('Hi nframes', nframes, 1)
  call check_int('Hi byte1', fi(frames(1,1)), 72)
  call check_int('Hi byte2', fi(frames(2,1)), 105)
  call check_int('Hi crc', fi(frames(9,1)), 149)  ! 0x95

  ! ---------- pack 13 digits (2 frames) ----------
  call str2b('1234567890123', b, n)
  call ft8u_pack(b, n, frames, f2, nframes, crc, ierr)
  call check_int('digits ierr', ierr, FT8U_OK)
  call check_int('digits nframes', nframes, 2)
  call check_int('digits f2(1)', f2(1), 1)
  call check_int('digits f2(2)', f2(2), 0)
  call check_int('digits f1 b1', fi(frames(1,1)), 49)
  call check_int('digits f1 b9', fi(frames(9,1)), 57)
  call check_int('digits f2 b1', fi(frames(1,2)), 48)   ! '0'
  call check_int('digits f2 b4', fi(frames(4,2)), 51)   ! '3'
  do i = 5, 8
    call check_int('digits f2 pad', fi(frames(i,2)), 0)
  end do
  call check_int('digits crc', fi(frames(9,2)), 133)    ! 0x85
  call ft8u_frame_bits(frames, f2, 1, c77)
  call check_str('digits f2=1 tail', c77(73:77), '01110')
  call ft8u_frame_bits(frames, f2, 2, c77)
  call check_str('digits f2=0 tail', c77(73:77), '00110')

  ! ---------- errors ----------
  call ft8u_pack(b, 0, frames, f2, nframes, crc, ierr)
  call check_int('empty -> EMPTY', ierr, FT8U_EMPTY)

  do i = 1, 144
    b(i) = int(iachar('A'), 1)
  end do
  call ft8u_pack(b, 144, frames, f2, nframes, crc, ierr)
  call check_int('144B -> TOO_LONG', ierr, FT8U_TOO_LONG)

  b(1) = transfer(int(z'F0', 2), b(1))
  b(2) = transfer(int(z'9F', 2), b(2))
  b(3) = transfer(int(z'98', 2), b(3))
  b(4) = transfer(int(z'80', 2), b(4))
  call ft8u_pack(b, 4, frames, f2, nframes, crc, ierr)
  call check_int('emoji -> OK', ierr, FT8U_OK)
  call check_int('emoji frames', nframes, 1)

  b(1) = int(iachar('A'), 1); b(2) = int(0, 1)
  call ft8u_pack(b, 2, frames, f2, nframes, crc, ierr)
  call check_int('NUL -> NUL', ierr, FT8U_NUL)

  ! ---------- RX complete ----------
  call ft8u_rx_reset()
  call str2b('1234567890123', b, n)
  call ft8u_pack(b, n, frames, f2, nframes, crc, ierr)
  f = frames(1:9, 1)
  call ft8u_rx_push(100, 1500, -5, 3, f, f2(1), text, textlen, state)
  call check_int('rx frame1 assembling', state, FT8U_RX_ASSEMBLING)
  f = frames(1:9, 2)
  call ft8u_rx_push(101, 1500, -5, 3, f, f2(2), text, textlen, state)
  call check_int('rx complete state', state, FT8U_RX_COMPLETE)
  call check_text('rx complete text', text, textlen, '1234567890123')

  ! ---------- RX CRC failure ----------
  call ft8u_rx_reset()
  f = frames(1:9, 1)
  call ft8u_rx_push(110, 1500, -5, 3, f, f2(1), text, textlen, state)
  f = frames(1:9, 2)
  f(9) = int(ieor(fi(f(9)), 1), 1)
  call ft8u_rx_push(111, 1500, -5, 3, f, f2(2), text, textlen, state)
  call check_int('rx crc fail state', state, FT8U_RX_CRC)

  ! ---------- RX timeout ----------
  call ft8u_rx_reset()
  f = frames(1:9, 1)
  call ft8u_rx_push(200, 1500, -5, 3, f, f2(1), text, textlen, state)
  call ft8u_rx_tick(203, text, textlen, state)
  call check_int('rx not yet timeout (3 slots)', state, 0)
  call ft8u_rx_tick(204, text, textlen, state)
  call check_int('rx timeout at 4 slots', state, FT8U_RX_TIMEOUT)

  ! ---------- frequency tolerance ----------
  call ft8u_rx_reset()
  f = frames(1:9, 1)
  call ft8u_rx_push(300, 1500, -5, 3, f, f2(1), text, textlen, state)
  f = frames(1:9, 2)
  call ft8u_rx_push(301, 1510, -5, 3, f, f2(2), text, textlen, state)
  call check_int('freq +10Hz merges', state, FT8U_RX_COMPLETE)
  call check_text('freq merges text', text, textlen, '1234567890123')

  call ft8u_rx_reset()
  f = frames(1:9, 1)
  call ft8u_rx_push(310, 1500, -5, 3, f, f2(1), text, textlen, state)
  f = frames(1:9, 2)
  call ft8u_rx_push(311, 1511, -5, 3, f, f2(2), text, textlen, state)
  call check_int('freq +11Hz splits (not complete)', state, FT8U_RX_CRC)

  ! ---------- summary ----------
  write (*, '(A,I3,A,I3)') 'PASS=', pass, '  FAIL=', fail
  if (fail /= 0) stop 1

contains

  integer function fi(x) result(v)
    integer(1), intent(in) :: x
    v = iand(x, 255)
  end function fi

  subroutine str2b(s, out, nout)
    character(len=*), intent(in) :: s
    integer(1), intent(out) :: out(*)
    integer, intent(out) :: nout
    integer :: k
    nout = len_trim(s)
    do k = 1, nout
      out(k) = int(iachar(s(k:k)), 1)
    end do
  end subroutine str2b

  subroutine check_int(name, got, want)
    character(len=*), intent(in) :: name
    integer, intent(in) :: got, want
    if (got == want) then
      pass = pass + 1
    else
      fail = fail + 1
      write (*, '(A,A,A,I6,A,I6)') 'FAIL ', name, ': got ', got, ' want ', want
    end if
  end subroutine check_int

  subroutine check_str(name, got, want)
    character(len=*), intent(in) :: name, got, want
    if (trim(got) == trim(want)) then
      pass = pass + 1
    else
      fail = fail + 1
      write (*, '(A,A,A,A,A,A,A)') 'FAIL ', name, ': got [', trim(got), '] want [', trim(want), ']'
    end if
  end subroutine check_str

  subroutine check_text(name, got, gotlen, want)
    character(len=*), intent(in) :: name, got, want
    integer, intent(in) :: gotlen
    if (gotlen == len(want) .and. got(1:gotlen) == want) then
      pass = pass + 1
    else
      fail = fail + 1
      write (*, '(A,A,A,A,A,A,I4)') 'FAIL ', name, ': got [', got(1:gotlen), &
                                     '] len=', gotlen, ' want [', want, ']'
    end if
  end subroutine check_text

end program ft8u_test
