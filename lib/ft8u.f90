module ft8u
  ! FT8 Unicode (i3=6) codec core: pack / frame bits / reassembly.
  ! Spec: FT8-Unicode-spec.md (layout d72|f2|i3, pad 0x00, CRC-8/ATM).
  implicit none
  private
  public :: ft8u_pack, ft8u_frame_bits, ft8u_rx_reset, ft8u_rx_push, &
            ft8u_rx_tick, crc8_atm, u8_check
  public :: ft8u_set_slot, ft8u_slot, ft8u_rx_flush, ft8u_out_pop
  public :: FT8U_MAX_FRAMES, FT8U_MAX_BYTES, FT8U_MAX_SESS
  public :: FT8U_OK, FT8U_EMPTY, FT8U_TOO_LONG, FT8U_NON_BMP, FT8U_NUL
  public :: FT8U_RX_ASSEMBLING, FT8U_RX_COMPLETE, FT8U_RX_CRC, &
            FT8U_RX_TIMEOUT, FT8U_RX_OVERFLOW

  integer, parameter :: FT8U_MAX_FRAMES = 16
  integer, parameter :: FT8U_MAX_BYTES  = 143
  integer, parameter :: FT8U_MAX_SESS   = 8

  integer, parameter :: FT8U_OK        = 0
  integer, parameter :: FT8U_EMPTY     = 1
  integer, parameter :: FT8U_TOO_LONG  = 2
  integer, parameter :: FT8U_NON_BMP   = 3
  integer, parameter :: FT8U_NUL       = 4

  integer, parameter :: FT8U_RX_ASSEMBLING = 0
  integer, parameter :: FT8U_RX_COMPLETE   = 1
  integer, parameter :: FT8U_RX_CRC        = 2
  integer, parameter :: FT8U_RX_TIMEOUT    = 3
  integer, parameter :: FT8U_RX_OVERFLOW   = 4

  type :: ft8u_sess_t
    logical :: active = .false.
    integer :: freq0 = 0
    integer :: first_slot = 0
    integer :: last_slot = 0
    integer :: nbytes = 0
    integer :: disp_len = 0
    integer(1) :: buf(FT8U_MAX_BYTES) = 0
    character(len=512) :: disp = '' 
  end type

  type(ft8u_sess_t), save :: sess(FT8U_MAX_SESS)

  ! Slot context set by the decoder main loop (UTC slot index).
  integer, save :: ft8u_cur_slot = 0

  ! Output ring: completed/timeout results for the decoder loop to print.
  integer, parameter :: FT8U_OUT_MAX = 32
  type :: ft8u_out_t
    character(len=512) :: text = ''
    integer :: textlen = 0
    integer :: state = 0
    integer :: freq = 0
    integer :: slot = 0
  end type
  type(ft8u_out_t), save :: outq(FT8U_OUT_MAX)
  integer, save :: outq_n = 0

  ! Per-slot payload dedupe (same frame reported by several decoder passes/frequencies).
  integer, parameter :: FT8U_DUP_MAX = 32
  integer, save :: dup_slot(FT8U_DUP_MAX) = 0
  integer(1), save :: dup_data(9, FT8U_DUP_MAX) = 0
  integer, save :: dup_n = 0, dup_head = 0

contains

  pure integer function b2i(x) result(v)
    integer(1), intent(in) :: x
    v = iand(x, 255)
  end function b2i

  pure integer function crc8_atm(b, n) result(crc)
    integer, intent(in) :: n
    integer(1), intent(in) :: b(n)
    integer :: i, k, v
    crc = 0
    do i = 1, n
      v = b2i(b(i))
      crc = ieor(crc, v)
      do k = 1, 8
        if (iand(crc, 128) /= 0) then
          crc = ieor(iand(crc*2, 255), 7)
        else
          crc = iand(crc*2, 255)
        end if
      end do
    end do
  end function crc8_atm

  subroutine u8_check(b, n, ierr)
    integer, intent(in) :: n
    integer(1), intent(in) :: b(n)
    integer, intent(out) :: ierr
    integer :: i, c, c1, c2, c3
    ierr = FT8U_OK
    i = 1
    do while (i <= n)
      c = b2i(b(i))
      if (c == 0) then
        ierr = FT8U_NUL
        return
      else if (c < 128) then
        i = i + 1
      else if (c >= 194 .and. c <= 223) then
        if (i + 1 > n) then
          ierr = FT8U_NON_BMP
          return
        end if
        c1 = b2i(b(i+1))
        if (c1 < 128 .or. c1 > 191) then
          ierr = FT8U_NON_BMP
          return
        end if
        i = i + 2
      else if (c >= 224 .and. c <= 239) then
        if (i + 2 > n) then
          ierr = FT8U_NON_BMP
          return
        end if
        c1 = b2i(b(i+1))
        c2 = b2i(b(i+2))
        if (c1 < 128 .or. c1 > 191 .or. c2 < 128 .or. c2 > 191) then
          ierr = FT8U_NON_BMP
          return
        end if
        if (c == 224 .and. c1 < 160) then       ! overlong
          ierr = FT8U_NON_BMP
          return
        end if
        if (c == 237 .and. c1 >= 160) then      ! surrogate D800-DFFF
          ierr = FT8U_NON_BMP
          return
        end if
        i = i + 3
      else if (c >= 240 .and. c <= 244) then
        if (i + 3 > n) then
          ierr = FT8U_NON_BMP
          return
        end if
        c1 = b2i(b(i+1))
        c2 = b2i(b(i+2))
        c3 = b2i(b(i+3))
        if (c1 < 128 .or. c1 > 191 .or. c2 < 128 .or. c2 > 191 .or. c3 < 128 .or. c3 > 191) then
          ierr = FT8U_NON_BMP
          return
        end if
        if (c == 240 .and. c1 < 144) then       ! overlong
          ierr = FT8U_NON_BMP
          return
        end if
        if (c == 244 .and. c1 > 143) then       ! > U+10FFFF
          ierr = FT8U_NON_BMP
          return
        end if
        i = i + 4
      else
        ierr = FT8U_NON_BMP
        return
      end if
    end do
  end subroutine u8_check

  subroutine ft8u_pack(b, n, frames, f2, nframes, crc, ierr)
    integer, intent(in) :: n
    integer(1), intent(in) :: b(n)
    integer(1), intent(out) :: frames(9, FT8U_MAX_FRAMES)
    integer, intent(out) :: f2(FT8U_MAX_FRAMES), nframes, crc, ierr
    integer(1) :: tb(FT8U_MAX_BYTES), data(FT8U_MAX_BYTES)
    integer :: i, s, e, L, dl

    s = 1
    do while (s <= n .and. b2i(b(s)) == 32)
      s = s + 1
    end do
    e = n
    do while (e >= s .and. b2i(b(e)) == 32)
      e = e - 1
    end do
    L = e - s + 1
    if (L <= 0) then
      ierr = FT8U_EMPTY
      return
    end if
    tb(1:L) = b(s:e)
    call u8_check(tb, L, ierr)
    if (ierr /= FT8U_OK) return
    if (L > FT8U_MAX_BYTES) then
      ierr = FT8U_TOO_LONG
      return
    end if

    nframes = (L + 9) / 9
    if (nframes > FT8U_MAX_FRAMES) then
      ierr = FT8U_TOO_LONG
      return
    end if

    dl = 9 * nframes - 1
    data = 0
    data(1:L) = tb(1:L)
    crc = crc8_atm(data, dl)

    frames = 0
    f2 = 0
    do i = 1, nframes - 1
      f2(i) = 1
      frames(1:9, i) = data(9*(i-1)+1 : 9*i)
    end do
    f2(nframes) = 0
    frames(1:8, nframes) = data(9*(nframes-1)+1 : 9*(nframes-1)+8)
    frames(9, nframes) = int(crc, 1)
    ierr = FT8U_OK
  end subroutine ft8u_pack

  subroutine ft8u_frame_bits(frames, f2, idx, c77)
    integer(1), intent(in) :: frames(9, FT8U_MAX_FRAMES)
    integer, intent(in) :: f2(FT8U_MAX_FRAMES), idx
    character(len=77), intent(out) :: c77
    integer :: i, j, k, byte
    k = 0
    do i = 1, 9
      byte = b2i(frames(i, idx))
      do j = 7, 0, -1
        k = k + 1
        if (btest(byte, j)) then
          c77(k:k) = '1'
        else
          c77(k:k) = '0'
        end if
      end do
    end do
    if (btest(f2(idx), 1)) then
      c77(73:73) = '1'
    else
      c77(73:73) = '0'
    end if
    if (btest(f2(idx), 0)) then
      c77(74:74) = '1'
    else
      c77(74:74) = '0'
    end if
    c77(75:77) = '110'
  end subroutine ft8u_frame_bits

  subroutine ft8u_rx_reset()
    integer :: i
    do i = 1, FT8U_MAX_SESS
      sess(i)%active = .false.
      sess(i)%freq0 = 0
      sess(i)%first_slot = 0
      sess(i)%last_slot = 0
      sess(i)%nbytes = 0
      sess(i)%disp_len = 0
      sess(i)%disp = '' 
    end do
    outq_n = 0
  end subroutine ft8u_rx_reset

  integer function find_sess(slot, freq) result(k)
    integer, intent(in) :: slot, freq
    integer :: i
    k = 0
    do i = 1, FT8U_MAX_SESS
      if (sess(i)%active) then
        if (abs(freq - sess(i)%freq0) <= 10 .and. &
            slot - sess(i)%last_slot >= 0 .and. &
            slot - sess(i)%last_slot <= 4) then
          k = i
          return
        end if
      end if
    end do
  end function find_sess

  subroutine alloc_sess(slot, freq, k)
    integer, intent(in) :: slot, freq
    integer, intent(out) :: k
    integer :: i, oldest, oldest_slot
    k = 0
    do i = 1, FT8U_MAX_SESS
      if (.not. sess(i)%active) then
        k = i
        exit
      end if
    end do
    if (k == 0) then
      oldest = 1
      oldest_slot = sess(1)%last_slot
      do i = 2, FT8U_MAX_SESS
        if (sess(i)%last_slot < oldest_slot) then
          oldest = i
          oldest_slot = sess(i)%last_slot
        end if
      end do
      k = oldest
    end if
    sess(k)%active = .true.
    sess(k)%freq0 = freq
    sess(k)%first_slot = slot
    sess(k)%last_slot = slot
    sess(k)%nbytes = 0
    sess(k)%disp_len = 0
    sess(k)%disp = '' 
    sess(k)%buf = 0
  end subroutine alloc_sess

  subroutine ft8u_set_slot(slot)
    integer, intent(in) :: slot
    ft8u_cur_slot = slot
  end subroutine ft8u_set_slot

  integer function ft8u_slot() result(s)
    s = ft8u_cur_slot
  end function ft8u_slot

  subroutine out_push(text, textlen, state, freq, slot)
    character(len=*), intent(in) :: text
    integer, intent(in) :: textlen, state, freq, slot
    integer :: i
    if (outq_n >= FT8U_OUT_MAX) then
      do i = 2, FT8U_OUT_MAX
        outq(i-1) = outq(i)
      end do
      outq_n = FT8U_OUT_MAX - 1
    end if
    outq_n = outq_n + 1
    outq(outq_n)%text = text
    outq(outq_n)%textlen = textlen
    outq(outq_n)%state = state
    outq(outq_n)%freq = freq
    outq(outq_n)%slot = slot
  end subroutine out_push

  logical function ft8u_out_pop(text, textlen, state, freq, slot) result(ok)
    character(len=*), intent(out) :: text
    integer, intent(out) :: textlen, state, freq, slot
    integer :: i
    ok = .false.
    if (outq_n <= 0) return
    text = outq(1)%text
    textlen = outq(1)%textlen
    state = outq(1)%state
    freq = outq(1)%freq
    slot = outq(1)%slot
    do i = 2, outq_n
      outq(i-1) = outq(i)
    end do
    outq_n = outq_n - 1
    ok = .true.
  end function ft8u_out_pop

  subroutine ft8u_rx_flush(slot)
    integer, intent(in) :: slot
    integer :: i
    character(len=512) :: tx
    integer :: tlen
    do i = 1, FT8U_MAX_SESS
      if (sess(i)%active) then
        if (slot - sess(i)%last_slot >= 4) then
          if (sess(i)%nbytes < 16) then
            ! Lone/noise frame: no verifiable content, drop silently.
            sess(i)%active = .false.
            sess(i)%nbytes = 0
            sess(i)%disp_len = 0
          else
            call finalize_sess(i, FT8U_RX_TIMEOUT, tx, tlen)
          end if
        end if
      end if
    end do
  end subroutine ft8u_rx_flush

  subroutine finalize_sess(k, state, text, textlen)
    integer, intent(in) :: k, state
    character(len=*), intent(out) :: text
    integer, intent(out) :: textlen
    if (state /= FT8U_RX_COMPLETE .and. sess(k)%disp_len > 0) then
      textlen = sess(k)%disp_len
      if (textlen > len(text)) textlen = len(text)
      text(1:textlen) = sess(k)%disp(1:textlen)
    else
      call sanitize(sess(k)%buf, sess(k)%nbytes, text, textlen)
    end if
    call out_push(text, textlen, state, sess(k)%freq0, sess(k)%first_slot)
    sess(k)%active = .false.
    sess(k)%nbytes = 0
    sess(k)%disp_len = 0
  end subroutine finalize_sess

  subroutine sanitize(b, n, text, textlen)
    integer, intent(in) :: n
    integer(1), intent(in) :: b(n)
    character(len=*), intent(out) :: text
    integer, intent(out) :: textlen
    integer :: i, j, m, c, c1, c2
    m = n
    do while (m >= 1)
      if (b2i(b(m)) /= 0) exit
      m = m - 1
    end do
    text = ''
    j = 0
    i = 1
    do while (i <= m)
      c = b2i(b(i))
      if (c < 128) then
        j = j + 1
        text(j:j) = achar(c)
        i = i + 1
      else if (c >= 194 .and. c <= 223) then
        if (i + 1 <= m) then
          c1 = b2i(b(i+1))
          if (c1 >= 128 .and. c1 <= 191) then
            j = j + 1; text(j:j) = achar(c)
            j = j + 1; text(j:j) = achar(c1)
            i = i + 2
          else
            j = j + 1; text(j:j) = achar(239)
            j = j + 1; text(j:j) = achar(191)
            j = j + 1; text(j:j) = achar(189)
            i = i + 1
          end if
        else
          j = j + 1; text(j:j) = achar(239)
          j = j + 1; text(j:j) = achar(191)
          j = j + 1; text(j:j) = achar(189)
          i = i + 1
        end if
      else if (c >= 224 .and. c <= 239) then
        if (i + 2 <= m) then
          c1 = b2i(b(i+1)); c2 = b2i(b(i+2))
          if (c1 >= 128 .and. c1 <= 191 .and. c2 >= 128 .and. c2 <= 191 .and. &
              .not.(c == 224 .and. c1 < 160) .and. .not.(c == 237 .and. c1 >= 160)) then
            j = j + 1; text(j:j) = achar(c)
            j = j + 1; text(j:j) = achar(c1)
            j = j + 1; text(j:j) = achar(c2)
            i = i + 3
          else
            j = j + 1; text(j:j) = achar(239)
            j = j + 1; text(j:j) = achar(191)
            j = j + 1; text(j:j) = achar(189)
            i = i + 1
          end if
        else
          j = j + 1; text(j:j) = achar(239)
          j = j + 1; text(j:j) = achar(191)
          j = j + 1; text(j:j) = achar(189)
          i = i + 1
        end if
      else
        j = j + 1; text(j:j) = achar(239)
        j = j + 1; text(j:j) = achar(191)
        j = j + 1; text(j:j) = achar(189)
        i = i + 1
      end if
    end do
    textlen = j
  end subroutine sanitize

  logical function ft8u_is_dup(slot, f) result(dup)
    integer, intent(in) :: slot
    integer(1), intent(in) :: f(9)
    integer :: i, k
    dup = .false.
    do i = 1, dup_n
      k = dup_head - i + 1
      if (k < 1) k = k + FT8U_DUP_MAX
      ! Content-based de-duplication limited to nearby slots: late/subtract passes
      ! re-decode the previous slot's frame under the current slot number, but an
      ! intentional retransmission many slots later must still be accepted.
      if (all(f == dup_data(:, k)) .and. abs(dup_slot(k) - slot) <= 2) then
        dup = .true.
        return
      end if
    end do
    dup_head = dup_head + 1
    if (dup_head > FT8U_DUP_MAX) dup_head = 1
    if (dup_n < FT8U_DUP_MAX) dup_n = dup_n + 1
    dup_slot(dup_head) = slot
    dup_data(:, dup_head) = f
  end function ft8u_is_dup
  subroutine sess_disp_gap(k, slot)
    integer, intent(in) :: k, slot
    integer :: missing, i
    character(len=3) :: ph
    ph = achar(239)//achar(191)//achar(189)  ! U+FFFD per missing frame
    if (sess(k)%nbytes <= 0) return
    missing = slot - sess(k)%last_slot - 1
    do i = 1, missing
      if (sess(k)%disp_len + 3 > len(sess(k)%disp)) exit
      sess(k)%disp(sess(k)%disp_len+1:sess(k)%disp_len+3) = ph
      sess(k)%disp_len = sess(k)%disp_len + 3
    end do
  end subroutine sess_disp_gap

  subroutine sess_disp_append(k, bytes, n)
    integer, intent(in) :: k, n
    integer(1), intent(in) :: bytes(*)
    integer :: i
    do i = 1, n
      if (sess(k)%disp_len + 1 > len(sess(k)%disp)) exit
      sess(k)%disp_len = sess(k)%disp_len + 1
      sess(k)%disp(sess(k)%disp_len:sess(k)%disp_len) = achar(b2i(bytes(i)))
    end do
  end subroutine sess_disp_append
  subroutine ft8u_rx_push(slot, freq, snr, dt, f, f2, text, textlen, state)
    integer, intent(in) :: slot, freq, snr, dt, f2
    integer(1), intent(in) :: f(9)
    character(len=*), intent(out) :: text
    integer, intent(out) :: textlen, state
    integer :: k, crc_rx, crc_calc
    logical :: was_empty

    text = ''
    textlen = 0
    state = FT8U_RX_ASSEMBLING
    if (f2 == 2 .or. f2 == 3) then
      state = 0
      return
    end if

    if (ft8u_is_dup(slot, f)) then
      state = FT8U_RX_ASSEMBLING
      return
    end if

    k = find_sess(slot, freq)
    if (k == 0) call alloc_sess(slot, freq, k)

    ! One frame per slot: ignore duplicate decodes of the same frame
    ! (early/deep/subtract passes may report it more than once).
    if (sess(k)%nbytes > 0 .and. slot == sess(k)%last_slot) then
      state = FT8U_RX_ASSEMBLING
      return
    end if

    if (f2 == 1) then
      if (sess(k)%nbytes + 9 > FT8U_MAX_BYTES) then
        sess(k)%active = .false.
        state = FT8U_RX_OVERFLOW
        return
      end if
      call sess_disp_gap(k, slot)
      sess(k)%buf(sess(k)%nbytes+1 : sess(k)%nbytes+9) = f(1:9)
      sess(k)%nbytes = sess(k)%nbytes + 9
      call sess_disp_append(k, f, 9)
      sess(k)%last_slot = slot
      textlen = sess(k)%disp_len
      if (textlen > len(text)) textlen = len(text)
      text(1:textlen) = sess(k)%disp(1:textlen)
      call out_push(text, textlen, FT8U_RX_ASSEMBLING, sess(k)%freq0, sess(k)%first_slot)
      state = FT8U_RX_ASSEMBLING
    else if (f2 == 0) then
      if (sess(k)%nbytes + 8 > FT8U_MAX_BYTES) then
        sess(k)%active = .false.
        state = FT8U_RX_OVERFLOW
        return
      end if
      was_empty = (sess(k)%nbytes == 0)
      call sess_disp_gap(k, slot)
      sess(k)%buf(sess(k)%nbytes+1 : sess(k)%nbytes+8) = f(1:8)
      sess(k)%nbytes = sess(k)%nbytes + 8
      call sess_disp_append(k, f, 8)
      crc_rx = b2i(f(9))
      crc_calc = crc8_atm(sess(k)%buf, sess(k)%nbytes)
      if (crc_calc == crc_rx) then
        state = FT8U_RX_COMPLETE
      else
        state = FT8U_RX_CRC
      end if
      if (state == FT8U_RX_CRC .and. was_empty) then
        ! Lone CRC failure: almost certainly noise, do not surface it.
        sess(k)%active = .false.
        sess(k)%nbytes = 0
        sess(k)%disp_len = 0
        state = 0
        return
      end if
      call finalize_sess(k, state, text, textlen)
    else
      state = 0
    end if
  end subroutine ft8u_rx_push

  subroutine ft8u_rx_tick(slot, text, textlen, state)
    integer, intent(in) :: slot
    character(len=*), intent(out) :: text
    integer, intent(out) :: textlen, state
    integer :: i
    text = ''
    textlen = 0
    state = 0
    do i = 1, FT8U_MAX_SESS
      if (sess(i)%active) then
        if (slot - sess(i)%last_slot >= 4) then
          if (sess(i)%nbytes < 16) then
            ! Lone/noise frame (<2 frames): not a real partial message.
            sess(i)%active = .false.
            sess(i)%nbytes = 0
            sess(i)%disp_len = 0
            cycle
          end if
          call finalize_sess(i, FT8U_RX_TIMEOUT, text, textlen)
          state = FT8U_RX_TIMEOUT
          return
        end if
      end if
    end do
  end subroutine ft8u_rx_tick

  subroutine ft8u_pack_c(bytes, n, frames, f2, nframes, ierr) bind(C, name="ft8u_pack_c")
    use iso_c_binding
    integer(c_int), value :: n
    integer(c_int8_t), intent(in) :: bytes(*)
    integer(c_int8_t), intent(out) :: frames(9, FT8U_MAX_FRAMES)
    integer(c_int), intent(out) :: f2(FT8U_MAX_FRAMES), nframes, ierr
    integer(1) :: b(FT8U_MAX_BYTES), fr(9, FT8U_MAX_FRAMES)
    integer :: i, ier, crc
    integer :: f2i(FT8U_MAX_FRAMES)
    do i = 1, min(n, FT8U_MAX_BYTES)
      b(i) = int(bytes(i), 1)
    end do
    call ft8u_pack(b, n, fr, f2i, nframes, crc, ier)
    do i = 1, FT8U_MAX_FRAMES
      f2(i) = int(f2i(i), c_int)
    end do
    do i = 1, 9
      frames(i, 1:FT8U_MAX_FRAMES) = int(fr(i, 1:FT8U_MAX_FRAMES), c_int8_t)
    end do
    ierr = ier
  end subroutine ft8u_pack_c

  subroutine ft8u_frame_bits_c(frames, f2, idx, c77) bind(C, name="ft8u_frame_bits_c")
    use iso_c_binding
    integer(c_int8_t), intent(in) :: frames(9, FT8U_MAX_FRAMES)
    integer(c_int), intent(in) :: f2(FT8U_MAX_FRAMES)
    integer(c_int), value :: idx
    character(c_char), intent(out) :: c77(77)
    integer(1) :: fr(9, FT8U_MAX_FRAMES)
    integer :: f2i(FT8U_MAX_FRAMES), i
    character(len=77) :: cc
    do i = 1, 9
      fr(i, 1:FT8U_MAX_FRAMES) = int(frames(i, 1:FT8U_MAX_FRAMES), 1)
    end do
    do i = 1, FT8U_MAX_FRAMES
      f2i(i) = int(f2(i))
    end do
    call ft8u_frame_bits(fr, f2i, int(idx), cc)
    do i = 1, 77
      c77(i) = cc(i:i)
    end do
  end subroutine ft8u_frame_bits_c

end module ft8u
